import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'strings.dart';

/* ───────────── date helpers (days as integers) ───────────── */
int dn(DateTime d) => DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000;
DateTime fd(int n) {
  final x = DateTime.fromMillisecondsSinceEpoch(n * 86400000, isUtc: true);
  return DateTime(x.year, x.month, x.day);
}

int dom(int n) => fd(n).day;
String iso(int n) {
  final d = fd(n);
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

int pd(String v) {
  final p = v.split('-');
  if (p.length != 3) return 0;
  final y = int.tryParse(p[0]), m = int.tryParse(p[1]), d = int.tryParse(p[2]);
  if (y == null || m == null || d == null || m < 1 || m > 12 || d < 1 || d > DateTime(y, m + 1, 0).day) return 0;
  return dn(DateTime(y, m, d));
}

/* ───────────── models ───────────── */
class Acc {
  String id, kd, n, num;
  double b, lim, used;
  int cl, du;
  bool cash;
  Acc({required this.id, required this.kd, this.n = '', this.num = '', this.b = 0, this.lim = 0, this.used = 0, this.cl = 0, this.du = 0, this.cash = false});
  Map<String, dynamic> toJson() => {'id': id, 'kd': kd, 'n': n, 'num': num, 'b': b, 'lim': lim, 'used': used, 'cl': cl, 'du': du, 'cash': cash};
  factory Acc.fromJson(Map j) => Acc(
      id: j['id'], kd: j['kd'], n: j['n'] ?? '', num: j['num'] ?? '',
      b: (j['b'] ?? 0).toDouble(), lim: (j['lim'] ?? 0).toDouble(), used: (j['used'] ?? 0).toDouble(),
      cl: j['cl'] ?? 0, du: j['du'] ?? 0, cash: j['cash'] ?? false);
}

class Rec {
  String? k, t, cc, cat;
  String typ, f, ac;
  double amt, mn, fl;
  int s;
  int? dom;
  bool pl, reminder;
  List<int> x;
  Rec({this.k, this.t, required this.typ, this.amt = 0, required this.f, required this.s, this.dom, required this.ac, this.cc, this.pl = false, this.reminder = true, this.cat, this.mn = 0, this.fl = 0, List<int>? x}) : x = x ?? [];
  Map<String, dynamic> toJson() => {'k': k, 't': t, 'typ': typ, 'amt': amt, 'f': f, 's': s, 'dom': dom, 'ac': ac, 'cc': cc, 'pl': pl, 'reminder': reminder, 'cat': cat, 'mn': mn, 'fl': fl, 'x': x};
  factory Rec.fromJson(Map j) => Rec(
      k: j['k'], t: j['t'], typ: j['typ'], amt: (j['amt'] ?? 0).toDouble(), f: j['f'], s: j['s'], dom: j['dom'],
      ac: j['ac'] ?? '', cc: j['cc'], pl: j['pl'] ?? false, reminder: j['reminder'] ?? true, cat: j['cat'],
      mn: (j['mn'] ?? 0).toDouble(), fl: (j['fl'] ?? 0).toDouble(), x: List<int>.from(j['x'] ?? []));
}

class Goal {
  String p;
  double amt, sv;
  int? dt;
  Goal({required this.p, required this.amt, this.sv = 0, this.dt});
  Map<String, dynamic> toJson() => {'p': p, 'amt': amt, 'sv': sv, 'dt': dt};
  factory Goal.fromJson(Map j) => Goal(p: j['p'], amt: (j['amt'] ?? 0).toDouble(), sv: (j['sv'] ?? 0).toDouble(), dt: j['dt']);
}

class SimItem {
  double amt;
  String cat, nm, ac;
  SimItem(this.amt, this.cat, this.nm, this.ac);
}

typedef Due = ({Rec r, int lc, int du});

/* ───────────── app state + money logic ───────────── */
const kDB = 'margen-data', kBK = 'margen-backup', kPK = 'margen-pin', kPrefs = 'margen';
const kCats = ['food', 'snack', 'social', 'services', 'school', 'transport', 'other'];
const kQuick = [('coffee', 45.0, 'snack'), ('tacos', 80.0, 'food')];

class AppState extends ChangeNotifier {
  late SharedPreferences sp;
  final List<Acc> A = [];
  final List<Rec> R = [];
  final List<Goal> G = [];
  final Map<String, String> PF = {};
  double U = 0;
  String lang = 'auto', th = 'system', mo = 'system';
  int ts = 100, rem = 3, off = 0;
  double reserve = 0;
  int incomeColorValue = incomeColor.value, expenseColorValue = expenseColor.value;
  bool showIncome = true, showExpenses = true;
  final Set<String> showCategories = {...kCats};
  bool tourSeen = false;
  final Map<String, int> catColors = {};
  int? lastSavedDay;
  DateTime? lastSavedAt;
  late int TD, cd, sd;
  String tab = 'home', cv = 'week';
  List<SimItem> sl = [];
  bool out = false, asked = false;

  Future<void> init() async {
    sp = await SharedPreferences.getInstance();
    try {
      final p = jsonDecode(sp.getString(kPrefs) ?? '{}');
      lang = p['lang'] ?? lang; th = p['th'] ?? th; mo = p['mo'] ?? mo;
      ts = p['ts'] ?? ts; rem = p['rem'] ?? rem; off = p['off'] ?? 0; reserve = (p['reserve'] ?? 0).toDouble();
      incomeColorValue = p['incomeColor'] ?? incomeColorValue;
      expenseColorValue = p['expenseColor'] ?? expenseColorValue;
      tourSeen = p['tourSeen'] ?? false;
      (p['catColors'] as Map? ?? {}).forEach((k, v) => catColors['$k'] = v as int);
    } catch (_) {}
    TD = dn(DateTime.now()) + off;
    cd = sd = TD;
    out = sp.containsKey(kBK);
    if (!out) load();
  }

  /* i18n */
  String get L => lang == 'auto' ? (PlatformDispatcher.instance.locale.languageCode == 'es' ? 'es' : 'en') : lang;
  String get loc => L == 'es' ? 'es_MX' : 'en_US';
  String t(String k) => kStr[L]![k] ?? k;
  String tr(String k, Map<String, String> m) {
    var s = t(k);
    m.forEach((a, b) => s = s.replaceAll('{$a}', b));
    return s;
  }

  String fmt(num n) => '${n < 0 ? '−' : ''}\$${NumberFormat('#,##0.##', loc).format(n.abs())}';
  String ds(int n, [String p = 'EEE, d MMM']) => DateFormat(p, loc).format(fd(n));
  String rel(int n) => n == 0 ? t('today_') : n == 1 ? t('tomorrow_') : n == -1 ? t('yesterday_') : n > 0 ? tr('inDays_', {'n': '$n'}) : tr('agoDays_', {'n': '${-n}'});

  /* persistence */
  void savePrefs() => sp.setString(kPrefs, jsonEncode({'lang': lang, 'th': th, 'mo': mo, 'ts': ts, 'rem': rem, 'off': off, 'reserve': reserve, 'incomeColor': incomeColorValue, 'expenseColor': expenseColorValue, 'tourSeen': tourSeen, 'catColors': catColors}));
  Map<String, dynamic> snapshot() => {'A': A.map((e) => e.toJson()).toList(), 'R': R.map((e) => e.toJson()).toList(), 'G': G.map((e) => e.toJson()).toList(), 'u': U, 'last': TD, 'pf': PF};
  void save() {
    if (!out) sp.setString(kDB, jsonEncode(snapshot()));
  }

  void restore(Map d) {
    A.addAll((d['A'] as List? ?? []).map((e) => Acc.fromJson(e)));
    R.addAll((d['R'] as List? ?? []).map((e) => Rec.fromJson(e)));
    G.addAll((d['G'] as List? ?? []).map((e) => Goal.fromJson(e)));
    U = (d['u'] ?? 0).toDouble();
    (d['pf'] as Map? ?? {}).forEach((k, v) => PF['$k'] = '$v');
    final last = d['last'] ?? TD;
    if (last < TD) {
      final to = TD;
      TD = last;
      roll(to);
    }
  }

  void load() {
    try {
      final s = sp.getString(kDB);
      if (s != null) restore(jsonDecode(s));
    } catch (_) {}
  }

  void wipe() {
    A.clear(); R.clear(); G.clear(); PF.clear();
    U = 0; off = 0; TD = dn(DateTime.now()); cd = sd = TD; sl = []; asked = false;
    savePrefs();
  }

  void changed() {
    save();
    notifyListeners();
  }

  /* money logic */
  bool hit(Rec r, int n) =>
      n >= r.s && !r.x.contains(n) && (r.f == 'once' ? n == r.s : r.f == 'daily' || (r.f == 'weekly' ? (n - r.s) % 7 == 0 : dom(n) == ((r.dom ?? dom(r.s)).clamp(1, DateTime(fd(n).year, fd(n).month + 1, 0).day))));
  List<Rec> evs(int n) => R.where((r) => hit(r, n)).toList();
  Acc acc(String? id) => A.firstWhere((a) => a.id == id, orElse: () => Acc(id: '', kd: 'd'));
  String an(String? id) {
    final a = acc(id);
    return a.cash ? t('cashN') : a.n.isNotEmpty ? '${a.n} ••${a.num}' : t('noacc');
  }

  double cashOf(Rec e) => e.typ == 'inc' ? e.amt : (e.typ == 'cl' || (e.typ == 'exp' && acc(e.ac).kd == 'c')) ? 0 : -e.amt;
  double sumDay(int n) => evs(n).fold(0.0, (s, e) => s + cashOf(e));
  double base() => U + A.where((a) => a.kd == 'd').fold(0.0, (s, a) => s + a.b);
  double bal(int n) {
    var b = base();
    if (n >= TD) {
      for (var m = TD; m <= n; m++) {
        b += sumDay(m);
      }
    } else {
      for (var m = n + 1; m < TD; m++) {
        b -= sumDay(m);
      }
    }
    return b;
  }

  double safe(int n) {
    var x = 1e12;
    for (var i = 0; i < 7; i++) {
      final b = bal(n + i);
      if (b < x) x = b;
    }
    return (x - reserve).clamp(0, double.infinity).toDouble();
  }

  double est(Acc a) {
    final e = evs(TD).where((x) => x.ac == a.id);
    return a.kd == 'd' ? a.b + e.fold(0.0, (s, x) => s + cashOf(x)) : a.lim - a.used - e.where((x) => x.typ == 'exp').fold(0.0, (s, x) => s + x.amt);
  }

  Acc? get cashAcc => A.cast<Acc?>().firstWhere((a) => a!.cash, orElse: () => null);
  String dA() => (A.cast<Acc?>().firstWhere((a) => a!.kd == 'd' && !a.cash, orElse: () => A.cast<Acc?>().firstWhere((a) => a!.kd == 'd', orElse: () => null)))?.id ?? '';
  String nm(Rec e) => e.k != null ? t(e.k!) : (e.t ?? '');

  void roll(int to) {
    for (var m = TD; m < to; m++) {
      for (final e in evs(m)) {
        final a = acc(e.ac), c = a.kd == 'c';
        final cc = e.cc != null ? acc(e.cc) : null;
        if (e.typ == 'inc' && !c) {
          if (a.id.isNotEmpty) { a.b += e.amt; } else { U += e.amt; }
        } else if (e.typ == 'exp') {
          if (c) { a.used += e.amt; } else if (a.id.isNotEmpty) { a.b -= e.amt; } else { U -= e.amt; }
        } else if (e.typ == 'due') {
          if (a.id.isNotEmpty) { a.b -= e.amt; } else { U -= e.amt; }
          if (cc != null && cc.kd == 'c') cc.used = (cc.used - e.amt).clamp(0, double.infinity).toDouble();
          e.amt = e.mn = e.fl = 0;
        }
      }
    }
    TD = to;
    cd = sd = to;
  }

  /// Applies (sign = 1) or reverses (sign = -1) the effect on balances of the
  /// occurrences of [r] that are already in the past (before TD).
  /// With [only], just that day's occurrence; otherwise all past ones.
  void applyPast(Rec r, int sign, {int? only}) {
    var count = 0;
    if (only != null) {
      if (only < TD && hit(r, only)) count = 1;
    } else {
      for (var m = r.s; m < TD; m++) {
        if (hit(r, m)) count++;
      }
    }
    if (count == 0 || (r.typ != 'inc' && r.typ != 'exp')) return;
    final a = acc(r.ac), c = a.kd == 'c', v = sign * count * r.amt;
    if (r.typ == 'inc' && !c) {
      if (a.id.isNotEmpty) { a.b += v; } else { U += v; }
    } else if (r.typ == 'exp') {
      if (c) { a.used += v; } else if (a.id.isNotEmpty) { a.b -= v; } else { U -= v; }
    }
  }

  int? nxt(Rec r, int n, int d) {
    for (var i = 0; i <= 62; i++) {
      if (hit(r, n + d * i)) return n + d * i;
    }
    return null;
  }

  Due? pendingClose() {
    for (final r in R) {
      if (r.typ == 'due' && r.amt == 0) {
        final c = R.cast<Rec?>().firstWhere((x) => x!.typ == 'cl' && x.cc == r.cc, orElse: () => null);
        final lc = c == null ? null : nxt(c, TD, -1), du = nxt(r, TD, 1);
        if (lc != null && du != null && du - lc <= 31) return (r: r, lc: lc, du: du);
      }
    }
    return null;
  }

  Due? dueSoon() {
    if (rem == 0) return null;
    for (final r in R) {
      if ((r.typ == 'due' || (r.typ == 'exp' && r.f != 'once')) && r.amt > 0 && r.reminder) {
        final du = nxt(r, TD, 1);
        if (du != null && du - TD <= rem) return (r: r, lc: 0, du: du);
      }
    }
    return null;
  }

  List<(int, Rec)> upcoming(int k) {
    final o = <(int, Rec)>[], seen = <Rec>{};
    for (var n = TD; n <= TD + 45 && o.length < k; n++) {
      for (final e in evs(n)) {
        if (!seen.contains(e) && o.length < k) { seen.add(e); o.add((n, e)); }
      }
    }
    return o;
  }

  List<(String, String)> accItems({bool debitOnly = false}) {
    final l = (debitOnly ? A.where((a) => a.kd == 'd') : A).map((a) => (a.id, a.cash ? t('cashN') : '${t(a.kd == 'd' ? 'debit' : 'credit')} · ${an(a.id)}')).toList();
    if (l.isEmpty) l.add(('', t('noacc')));
    return l;
  }

  void sample() {
    final k = Map<String, String>.from(PF);
    wipe();
    PF.addAll(k);
    A.addAll([
      Acc(id: 'd1', kd: 'd', n: 'BBVA', num: '2866', b: 700),
      Acc(id: 'd2', kd: 'd', n: 'Plata', num: '2665', b: 350),
      Acc(id: 'c1', kd: 'c', n: 'Plata', num: '0433', lim: 10000, used: 2300, cl: dom(TD), du: dom(TD + 6)),
      Acc(id: 'cash', kd: 'd', cash: true, b: 200),
    ]);
    R.addAll([
      Rec(k: 'allow', typ: 'inc', amt: 1500, f: 'weekly', s: TD - 2, ac: 'd1', pl: true),
      Rec(k: 'gym', typ: 'exp', amt: 450, f: 'monthly', s: TD - 60, dom: dom(TD + 2), ac: 'd1', pl: true),
      Rec(k: 'ccl', typ: 'cl', f: 'monthly', s: TD - 60, dom: dom(TD), ac: 'd1', cc: 'c1', pl: true),
      Rec(k: 'spot', typ: 'exp', amt: 129, f: 'monthly', s: TD - 60, dom: dom(TD + 4), ac: 'd1', pl: true),
      Rec(k: 'cdu', typ: 'due', f: 'monthly', s: TD - 60, dom: dom(TD + 6), ac: 'd1', cc: 'c1', pl: true),
    ]);
    G.add(Goal(p: 'w', amt: 500, sv: 200));
  }

  /* session */
  String? get pin => sp.getString(kPK);
  String hp(String s) => sha256.convert(utf8.encode('margen:$s')).toString();
  Map? backup() {
    try { return jsonDecode(sp.getString(kBK) ?? 'null'); } catch (_) { return null; }
  }

  bool logout() {
    try {
      sp.setString(kBK, jsonEncode({'d': snapshot(), 'off': off}));
    } catch (_) { return false; }
    out = true;
    wipe();
    tab = 'home';
    sp.remove(kDB);
    notifyListeners();
    return true;
  }

  void login() {
    final b = backup();
    if (b != null) {
      off = b['off'] ?? 0;
      TD = dn(DateTime.now()) + off;
      cd = sd = TD;
      restore(Map.from(b['d']));
      cd = sd = TD;
    }
    sp.remove(kBK);
    out = false;
    tab = 'home';
    savePrefs();
    changed();
  }

  void startOver() {
    sp.remove(kBK);
    sp.remove(kPK);
    out = false;
    tab = 'home';
    changed();
  }
}

/* ───────────── theme ───────────── */
class Pal {
  final Color bg, sf, ink, mut, pri, pos, cau, ln, tint, gt, onp, simd;
  const Pal(this.bg, this.sf, this.ink, this.mut, this.pri, this.pos, this.cau, this.ln, this.tint, this.gt, this.onp, this.simd);
}

const kLight = Pal(Color(0xFFFAFAF7), Colors.white, Color(0xFF1B1B1F), Color(0xFF5A5F66), Color(0xFF1F5F8B), Color(0xFF1B6B4A), Color(0xFFA34100), Color(0xFFD9DBD6), Color(0xFFE6F0F7), Color(0xFFE3F2EA), Colors.white, Color(0xFF4B78A8));
const kDark = Pal(Color(0xFF121316), Color(0xFF1C1E22), Color(0xFFECEDEF), Color(0xFFA8ADB5), Color(0xFF8FC3EA), Color(0xFF7DD3A8), Color(0xFFFFA46B), Color(0xFF3A3D43), Color(0xFF1B2B38), Color(0xFF173324), Color(0xFF0F1A24), Color(0xFF9EC9F4));
Pal pal(BuildContext c) => Theme.of(c).brightness == Brightness.dark ? kDark : kLight;

ThemeData themeFor(Brightness b) {
  final p = b == Brightness.dark ? kDark : kLight;
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    scaffoldBackgroundColor: p.bg,
    colorScheme: ColorScheme.fromSeed(seedColor: p.pri, brightness: b).copyWith(primary: p.pri, onPrimary: p.onp, surface: p.sf),
    inputDecorationTheme: InputDecorationTheme(border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(48, 48), shape: const StadiumBorder())),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), shape: const StadiumBorder(), side: BorderSide(color: p.pri, width: 2))),
  );
}

final messengerKey = GlobalKey<ScaffoldMessengerState>();
void snack(String m, {String? label, VoidCallback? onTap, int secs = 6}) {
  messengerKey.currentState?.hideCurrentSnackBar();
  messengerKey.currentState?.showSnackBar(SnackBar(
    content: Text(m),
    duration: Duration(seconds: secs),
    behavior: SnackBarBehavior.floating,
    showCloseIcon: true,
    action: label == null ? null : SnackBarAction(label: label, onPressed: onTap ?? () {}),
  ));
}

/* ───────────── entry ───────────── */
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting();
  final s = AppState();
  await s.init();
  runApp(MargenApp(s));
}

class MargenApp extends StatelessWidget {
  final AppState s;
  const MargenApp(this.s, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: s,
    builder: (c, _) => MaterialApp(
      title: 'Margen',
      scaffoldMessengerKey: messengerKey,
      debugShowCheckedModeBanner: false,
      themeMode: s.th == 'dark' ? ThemeMode.dark : s.th == 'light' ? ThemeMode.light : ThemeMode.system,
      theme: themeFor(Brightness.light),
      darkTheme: themeFor(Brightness.dark),
      locale: Locale(s.L),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(s.ts / 100)),
        child: WebPhonePreview(child: child!),
      ),
      home: Shell(s),
    ),
  );
}

class WebPhonePreview extends StatelessWidget {
  final Widget child;
  const WebPhonePreview({super.key, required this.child});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final viewport = MediaQuery.sizeOf(context);
          final availableWidth = constraints.maxWidth.isFinite ? constraints.maxWidth : viewport.width;
          if (!kIsWeb || availableWidth < 900) return child;

          final availableHeight = constraints.maxHeight.isFinite ? constraints.maxHeight : viewport.height;
          final width = math.min(430.0, (availableWidth - 64).clamp(260.0, 430.0).toDouble());
          final height = (availableHeight - 48).clamp(360.0, 880.0).toDouble();
          final contentSize = Size(width - 18, height - 64);

          return SizedBox.expand(
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -0.15),
                  radius: 1.15,
                  colors: [Color(0xFF252B34), Color(0xFF101216)],
                ),
              ),
              child: Center(
                child: Container(
                  width: width,
                  height: height,
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: const Color(0xFF070809),
                    borderRadius: BorderRadius.circular(46),
                    border: Border.all(color: const Color(0xFF454A52), width: 2),
                    boxShadow: const [
                      BoxShadow(color: Color(0x66000000), blurRadius: 36, offset: Offset(0, 20)),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(36),
                    child: Column(
                      children: [
                        SizedBox(
                          height: 28,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Positioned.fill(
                                child: ColoredBox(
                                  color: const Color(0xFF08090B),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 18),
                                    child: Row(
                                      children: [
                                        const Text('9:41', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                                        const Spacer(),
                                        const Icon(Icons.signal_cellular_alt, color: Colors.white, size: 14),
                                        const SizedBox(width: 4),
                                        const Icon(Icons.wifi, color: Colors.white, size: 14),
                                        const SizedBox(width: 4),
                                        const Icon(Icons.battery_full, color: Colors.white, size: 16),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              Container(
                                width: 74,
                                height: 15,
                                decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(12)),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: MediaQuery(
                            data: MediaQuery.of(context).copyWith(
                              size: contentSize,
                              padding: EdgeInsets.zero,
                              viewPadding: EdgeInsets.zero,
                            ),
                            child: child,
                          ),
                        ),
                        Container(
                          height: 18,
                          color: const Color(0xFF08090B),
                          alignment: Alignment.center,
                          child: Container(
                            width: 92,
                            height: 4,
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}
/* ───────────── shared widgets ───────────── */
Widget card(BuildContext c, Widget child, {Color? border, Color? bg}) {
  final p = pal(c);
  return Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: bg ?? p.sf, borderRadius: BorderRadius.circular(16), border: Border.all(color: border ?? p.ln)),
    child: child,
  );
}

Text muted(BuildContext c, String s) => Text(s, style: TextStyle(color: pal(c).mut, fontSize: 14));
Text big(String s, {Color? color}) => Text(s, style: TextStyle(fontSize: 36, fontWeight: FontWeight.w700, color: color));
Widget h1(String s) => Padding(padding: const EdgeInsets.only(bottom: 12), child: Semantics(header: true, child: Text(s, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700))));
Widget h2(String s) => Padding(padding: const EdgeInsets.only(top: 20, bottom: 4), child: Text(s, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)));

const incomeColor = Color(0xFF16834B);
const expenseColor = Color(0xFFD84A8C);
const basicEntryColors = <int, Color>{
  0xFF16834B: Color(0xFF16834B), 0xFF2E7D32: Color(0xFF2E7D32),
  0xFF1976D2: Color(0xFF1976D2), 0xFF8E24AA: Color(0xFF8E24AA),
  0xFFD84A8C: Color(0xFFD84A8C), 0xFFE53935: Color(0xFFE53935),
  0xFFFF8F00: Color(0xFFFF8F00), 0xFF546E7A: Color(0xFF546E7A),
};

Widget evRow(BuildContext c, AppState s, Rec e, int? n) {
  final p = pal(c);
  final color = e.typ == 'inc' ? Color(s.incomeColorValue) : e.typ == 'exp' ? Color(s.expenseColorValue) : p.cau;
  final recent = n == s.lastSavedDay && s.lastSavedAt != null && DateTime.now().difference(s.lastSavedAt!).inSeconds < 4;
  final canEdit = n != null && (e.typ == 'exp' || e.typ == 'inc');
  Widget right = const SizedBox();
  if (e.typ == 'cl') {
    right = OutlinedButton(onPressed: () => paySheet(c, s, e.cc!), child: Text(s.t('payB')));
  } else if (e.amt != 0) {
    right = Text('${e.typ == 'inc' ? '+' : '−'}${s.fmt(e.amt)}', style: TextStyle(fontWeight: FontWeight.w700, color: color));
  } else if (e.typ == 'due') {
    right = muted(c, s.t('pend'));
  }
  return Container(
    margin: const EdgeInsets.symmetric(vertical: 4),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(color: p.sf, borderRadius: BorderRadius.circular(12), border: Border.all(color: e.pl ? p.ln : p.mut, width: e.pl ? 1 : 2)),
    child: IntrinsicHeight(
      child: Row(children: [
        AnimatedContainer(duration: const Duration(milliseconds: 350), width: 5, color: recent ? p.pos : (e.pl ? color : p.mut)),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(children: [
              Icon(e.typ == 'inc' ? Icons.south_west_rounded : e.typ == 'exp' ? Icons.north_east_rounded : Icons.credit_card_outlined, color: color, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.nm(e), style: const TextStyle(fontWeight: FontWeight.w700)),
                Row(children: [
                  Text('${e.pl ? s.t('pl') : s.t('sp')} · ', style: TextStyle(color: p.mut, fontSize: 14)),
                  if (e.cat != null) ...[
                    Container(width: 8, height: 8, decoration: BoxDecoration(color: Color(s.catColors[e.cat] ?? _categoryColors[e.cat] ?? p.pri.value), shape: BoxShape.circle)),
                    const SizedBox(width: 4),
                    Text('${s.t(e.cat!)} · ', style: TextStyle(color: p.mut, fontSize: 14)),
                  ],
                  Expanded(child: Text(s.an(e.cc ?? e.ac), style: TextStyle(color: p.mut, fontSize: 14), overflow: TextOverflow.ellipsis)),
                ]),
              ])),
              right,
              if (e.pl && e.f != 'once' && (e.typ == 'exp' || e.typ == 'due'))
                IconButton(
                  tooltip: s.t(e.reminder ? 'reminderOn' : 'reminderOff'),
                  icon: Icon(e.reminder ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, color: e.reminder ? p.pri : p.mut),
                  onPressed: () { e.reminder = !e.reminder; s.changed(); },
                ),
              if (canEdit)
                IconButton(
                  tooltip: s.tr('edA', {'x': '${s.nm(e)} ${s.fmt(e.amt)}'}),
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => editSheet(c, s, e, n),
                ),
            ]),
          ),
        ),
      ]),
    ),
  );
}

const _categoryColors = <String, int>{
  'food': 0xFFB85C38, 'snack': 0xFFB8860B, 'social': 0xFF8E5BB7,
  'services': 0xFF267A78, 'school': 0xFF386CB0, 'transport': 0xFF4E7D32,
  'other': 0xFF737780,
};

const _colorChoices = <int, Color>{
  0xFF386CB0: Color(0xFF386CB0), 0xFFB85C38: Color(0xFFB85C38),
  0xFF8E5BB7: Color(0xFF8E5BB7), 0xFF267A78: Color(0xFF267A78),
  0xFF4E7D32: Color(0xFF4E7D32), 0xFFB8860B: Color(0xFFB8860B),
};

List<Widget> upcomingList(BuildContext c, AppState s) {
  final u = s.upcoming(3);
  if (u.isEmpty) return [muted(c, s.t('none'))];
  return [for (final (n, e) in u) ...[Padding(padding: const EdgeInsets.only(top: 8), child: muted(c, s.ds(n))), evRow(c, s, e, n)]];
}

/* ───────────── form helpers ───────────── */
double parseAmount(dynamic value) => double.parse('$value'.replaceAll(',', '').trim());

class ThousandsSeparatorInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final raw = newValue.text.replaceAll(',', '');
    if (raw.isEmpty) return newValue;
    final parts = raw.split('.');
    if (parts.length > 2 || parts.first.isEmpty || !RegExp(r'^\d+$').hasMatch(parts.first)) return oldValue;
    final grouped = NumberFormat('#,##0', 'en_US').format(int.parse(parts.first));
    final formatted = grouped + (parts.length == 2 ? '.${parts[1]}' : '');
    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: formatted.length));
  }
}

Widget tf(Map<String, dynamic> v, String k, String label, {String? init, bool number = false, bool req = false, int? max, bool pass = false, bool intOnly = false, double? min, double? maxV, String? reqMsg, String? helperText, bool email = false}) {
  v.putIfAbsent(k, () => init ?? '');
  return Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextFormField(
      initialValue: '${v[k]}',
      obscureText: pass,
      maxLength: max,
      keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : (intOnly ? TextInputType.number : null),
      inputFormatters: intOnly && max != null ? [FilteringTextInputFormatter.digitsOnly] : k == 'lim' ? [ThousandsSeparatorInputFormatter()] : number ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))] : null,
      decoration: InputDecoration(labelText: label, counterText: '', helperText: helperText),
      onChanged: (x) => v[k] = x,
      validator: (x) {
        final s = (x ?? '').trim();
        if (req && s.isEmpty) return reqMsg ?? 'Required';
        if (number && s.isNotEmpty) {
          final d = double.tryParse(s.replaceAll(',', ''));
          if (d == null || d < (min ?? 0.01) || (maxV != null && d > maxV)) return reqMsg ?? 'Required';
        }
        return null;
      },
    ),
  );
}

Widget dd(Map<String, dynamic> v, String k, String label, List<(String, String)> items, StateSetter setS, {void Function(String)? onCh}) {
  if (!items.any((e) => e.$1 == v[k])) v[k] = items.isEmpty ? '' : items.first.$1;
  return Padding(
    padding: const EdgeInsets.only(top: 12),
    child: DropdownButtonFormField<String>(
      initialValue: v[k],
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [for (final e in items) DropdownMenuItem(value: e.$1, child: Text(e.$2, overflow: TextOverflow.ellipsis))],
      onChanged: (x) {
        if (x == null) return;
        setS(() => v[k] = x);
        onCh?.call(x);
      },
    ),
  );
}

Widget dateField(BuildContext c, AppState s, Map<String, dynamic> v, String k, String label, StateSetter setS, {int? min, int? max}) {
  final n = pd('${v[k] ?? ''}');
  return Padding(
    padding: const EdgeInsets.only(top: 12),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () async {
        final now = n == 0 ? s.TD : n;
        final r = await showDatePicker(context: c, initialDate: fd(now), firstDate: fd(min ?? s.TD - 3650), lastDate: fd(max ?? s.TD + 3650));
        if (r != null) setS(() => v[k] = iso(dn(r)));
      },
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, suffixIcon: const Icon(Icons.calendar_today_outlined)),
        child: Text(n == 0 ? '' : s.ds(n, 'd MMMM yyyy')),
      ),
    ),
  );
}

Future<void> formSheet(BuildContext ctx, AppState s, String title, Map<String, dynamic> v, List<Widget> Function(BuildContext, StateSetter) body, String? Function() onOk, {String? ok}) {
  final key = GlobalKey<FormState>();
  String? err;
  return showModalBottomSheet(
    context: ctx,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Form(
            key: key,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ...body(c, setS),
              if (err != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(err!, style: TextStyle(color: pal(c).cau, fontWeight: FontWeight.w600))),
              const SizedBox(height: 20),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(onPressed: () => Navigator.pop(c), child: Text(s.t('cancel'))),
                const SizedBox(width: 12),
                FilledButton(
                  onPressed: () {
                    if (!key.currentState!.validate()) return;
                    final m = onOk();
                    if (m != null) {
                      setS(() => err = m);
                    } else {
                      Navigator.pop(c);
                    }
                  },
                  child: Text(ok ?? s.t('save')),
                ),
              ]),
            ]),
          ),
        ),
      ),
    ),
  );
}

Future<bool> confirm(BuildContext c, AppState s, String title, String body, String ok) async {
  final r = await showDialog<bool>(
    context: c,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: Text(s.t('cancel'))), FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok))],
    ),
  );
  return r ?? false;
}

/* ───────────── sheets ───────────── */
void addMov(BuildContext ctx, AppState s, {String ty = 'exp', String fr = 'once'}) {
  final preferredDebit = s.dA();
  final v = <String, dynamic>{'typ': ty, 'cat': 'food', 'f': fr, 'dt': iso(s.TD), 'weekday': '${fd(s.TD).weekday}', 'ac': preferredDebit.isNotEmpty ? preferredDebit : s.A.isNotEmpty ? s.A.first.id : ''};
  formSheet(ctx, s, s.t('add'), v, (c, setS) => [
    dd(v, 'typ', s.t('type'), [('exp', s.t('exp')), ('inc', s.t('inc'))], setS),
    tf(v, 'desc', s.t('desc'), max: 40),
    tf(v, 'amt', s.t('amt'), number: true, req: true),
    if (v['typ'] == 'exp') dd(v, 'cat', s.t('cat'), [for (final k in kCats) (k, s.t(k))], setS),
    dd(v, 'f', s.t('rep'), [('once', s.t('once')), ('daily', s.t('daily')), ('weekly', s.t('weekly')), ('monthly', s.t('monthly'))], setS),
    if (v['f'] == 'weekly') dd(v, 'weekday', s.t('weekday'), [for (var i = 1; i <= 7; i++) ('$i', DateFormat('EEEE', s.loc).format(fd(dn(DateTime(2024, 1, i)))))], setS, onCh: (x) { final target = int.parse(x); final current = fd(s.TD).weekday; v['dt'] = iso(s.TD + ((target - current + 7) % 7)); }),
    if (v['f'] != 'weekly' && !(v['typ'] == 'inc' && v['f'] == 'daily')) dateField(c, s, v, 'dt', s.t('date'), setS),
    dd(v, 'ac', s.t('acc'), s.accItems(), setS),
  ], () {
    final inc = v['typ'] == 'inc', f = v['f'] as String, desc = (v['desc'] as String).trim();
    final r = Rec(
        t: desc.isNotEmpty ? desc : (inc ? s.t(f != 'once' ? 'fixedInc' : 'inc') : s.t(v['cat'])),
        typ: v['typ'], amt: parseAmount(v['amt']), f: f, s: pd(v['dt']), ac: v['ac'], pl: f != 'once', cat: inc ? null : v['cat']);
    final m = '${s.t(inc ? (f != 'once' ? 'addedInc' : 'addedInc1') : 'addedExp')}: ${s.fmt(r.amt)}';
    s.R.add(r);
    s.lastSavedDay = r.s; s.lastSavedAt = DateTime.now();
    s.applyPast(r, 1); // past-dated entries count right away
    s.changed();
    snack(m, label: s.t('undo'), secs: 8, onTap: () { s.applyPast(r, -1); s.R.remove(r); s.changed(); });
    return null;
  });
}

Future<void> addCard(BuildContext ctx, AppState s, {String kd = 'd'}) async {
  var createdFirstCredit = false;
  final v = <String, dynamic>{'kd': kd, 'b': '0'};
  await formSheet(ctx, s, s.t('addC'), v, (c, setS) {
    final cr = v['kd'] == 'c';
    return [
      dd(v, 'kd', s.t('type'), [('d', s.t('debit')), ('c', s.t('credit'))], setS),
      tf(v, 'n', s.t('bank'), req: true, max: 20),
      tf(v, 'num', s.t('l4'), req: true, max: 4, intOnly: true),
      if (!cr) tf(v, 'b', s.t('cur'), number: true, min: 0, req: true),
      if (cr) ...[
        tf(v, 'lim', s.t('lim'), number: true, req: true, helperText: s.t('numberFormat')),
        tf(v, 'cl', s.t('clo'), number: true, req: true, min: 1, maxV: 31),
        tf(v, 'du', s.t('due'), number: true, req: true, min: 1, maxV: 31),
      ],
      Padding(padding: const EdgeInsets.only(top: 12), child: muted(c, s.t('priv'))),
    ];
  }, () {
    final cr = v['kd'] == 'c', id = 'a${DateTime.now().millisecondsSinceEpoch}';
    if (cr) {
      s.A.add(Acc(id: id, kd: 'c', n: v['n'], num: v['num'], lim: parseAmount(v['lim']), cl: parseAmount(v['cl']).round(), du: parseAmount(v['du']).round()));
      final d1 = s.dA();
      s.R.addAll([
        Rec(k: 'ccl', typ: 'cl', f: 'monthly', s: s.TD, dom: parseAmount(v['cl']).round(), ac: d1, cc: id, pl: true),
        Rec(k: 'cdu', typ: 'due', f: 'monthly', s: s.TD, dom: parseAmount(v['du']).round(), ac: d1, cc: id, pl: true),
      ]);
    } else {
      s.A.add(Acc(id: id, kd: 'd', n: v['n'], num: v['num'], b: parseAmount(v['b'])));
    }
    s.changed();
    createdFirstCredit = cr;
    return null;
  });
  if (createdFirstCredit && !s.asked && ctx.mounted) {
    s.asked = true;
    await showDialog<void>(context: ctx, barrierDismissible: false, builder: (dialogContext) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(s.t('remTitle')),
        content: Text(s.t('rem')),
        actions: [
          TextButton(onPressed: () { s.rem = 0; s.savePrefs(); Navigator.pop(dialogContext); }, child: Text(s.t('noThanks'))),
          FilledButton(onPressed: () { s.rem = 3; s.savePrefs(); Navigator.pop(dialogContext); }, child: Text(s.t('yes'))),
        ],
      ),
    ));
  }
}

void addGoal(BuildContext ctx, AppState s) {
  final v = <String, dynamic>{'p': 'w', 'dt': iso(s.TD + 1)};
  formSheet(ctx, s, s.t('addG'), v, (c, setS) => [
    dd(v, 'p', s.t('gper'), [('w', s.t('weekly')), ('d', s.t('daily')), ('m', s.t('monthly')), ('by', s.t('byDate'))], setS),
    if (v['p'] == 'by') dateField(c, s, v, 'dt', s.t('gbd'), setS, min: s.TD + 1),
    tf(v, 'amt', s.t('gamt'), number: true, req: true),
  ], () {
    s.G.add(Goal(p: v['p'], amt: parseAmount(v['amt']), dt: v['p'] == 'by' ? pd(v['dt']) : null));
    s.changed();
    return null;
  });
}

void savingsSheet(BuildContext ctx, AppState s, Goal g) {
  final v = <String, dynamic>{'ac': s.dA()};
  formSheet(ctx, s, s.t('plus'), v, (c, setS) => [
    tf(v, 'amt', s.t('amt'), number: true, req: true),
    dd(v, 'ac', s.t('goalFrom'), s.accItems(debitOnly: true), setS),
  ], () {
    final amount = parseAmount(v['amt']);
    final account = s.acc(v['ac']);
    if (account.id.isNotEmpty && amount > s.est(account)) return s.t('goalInsufficient');
    if (account.id.isEmpty && amount > s.bal(s.TD)) return s.t('goalInsufficient');
    if (account.id.isNotEmpty) { account.b -= amount; } else { s.U -= amount; }
    g.sv += amount;
    s.changed();
    snack(s.t('goalContribOk'), label: s.t('undo'), secs: 8, onTap: () {
      if (account.id.isNotEmpty) { account.b += amount; } else { s.U += amount; }
      g.sv -= amount;
      s.changed();
    });
    return null;
  });
}

void paySheet(BuildContext ctx, AppState s, String cc) {
  final r = s.R.cast<Rec?>().firstWhere((x) => x!.typ == 'due' && x.cc == cc, orElse: () => null);
  if (r == null) return;
  final o = r.amt;
  final v = <String, dynamic>{'pk': 'fl'};
  String init(double x) => x == 0 ? '' : '$x';
  formSheet(ctx, s, '${s.t('payT')} · ${s.an(cc)}', v, (c, setS) => [
    Padding(padding: const EdgeInsets.only(top: 8), child: muted(c, s.t('payH'))),
    tf(v, 'mn', s.t('mn'), number: true, req: true, init: init(r.mn)),
    tf(v, 'fl', s.t('fl'), number: true, req: true, init: init(r.fl)),
    dd(v, 'pk', s.t('pk'), [('fl', s.t('fl')), ('mn', s.t('mn'))], setS),
  ], () {
    final mn = parseAmount(v['mn']), fl = parseAmount(v['fl']);
    if (mn > fl) return s.t('errMn');
    r.mn = mn; r.fl = fl; r.amt = v['pk'] == 'fl' ? fl : mn;
    s.changed();
    snack(s.t('payOk'), label: s.t('undo'), secs: 8, onTap: () { r.amt = o; s.changed(); });
    return null;
  });
}

void deleteEv(AppState s, Rec r, int n) {
  final once = r.f == 'once', i = s.R.indexOf(r), lab = '${s.nm(r)} ${s.fmt(r.amt)}';
  s.applyPast(r, -1, only: n); // take it out of the balance if it already happened
  if (once) { s.R.remove(r); } else { r.x.add(n); }
  s.changed();
  snack(s.t('dEvOk'), label: s.t('undo'), secs: 8, onTap: () {
    if (once) { s.R.insert(i.clamp(0, s.R.length), r); } else { r.x.remove(n); }
    s.applyPast(r, 1, only: n);
    s.changed();
  });
  debugPrint(s.tr('dEvU', {'x': lab}));
}

void editSheet(BuildContext ctx, AppState s, Rec r, int n) {
  final ex = r.typ == 'exp';
  final v = <String, dynamic>{'cat': r.cat ?? 'other', 'ac': r.ac};
  formSheet(ctx, s, s.t('edit'), v, (c, setS) => [
    tf(v, 'nm', s.t('nmL'), init: s.nm(r), req: true, max: 40),
    tf(v, 'amt', s.t('amt'), number: true, req: true, init: '${r.amt}'),
    if (ex) dd(v, 'cat', s.t('cat'), [for (final k in kCats) (k, s.t(k))], setS),
    dd(v, 'ac', s.t('acc'), s.accItems(), setS),
    if (r.f != 'once') Padding(padding: const EdgeInsets.only(top: 12), child: muted(c, s.t('editRep'))),
    Padding(
      padding: const EdgeInsets.only(top: 16),
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 48), foregroundColor: pal(c).cau, side: BorderSide(color: pal(c).cau, width: 2)),
        onPressed: () { Navigator.pop(c); deleteEv(s, r, n); },
        child: Text(s.t('dEv')),
      ),
    ),
  ], () {
    final nv = (v['nm'] as String).trim();
    s.applyPast(r, -1, only: n); // undo the old effect if this day already passed
    if (nv.isNotEmpty && nv != s.nm(r)) { r.t = nv; r.k = null; }
    r.amt = parseAmount(v['amt']);
    if (ex) r.cat = v['cat'];
    r.ac = v['ac'];
    s.applyPast(r, 1, only: n); // apply the corrected one
    s.changed();
    snack(s.t('editOk'));
    return null;
  });
}

void cashSheet(BuildContext ctx, AppState s) {
  final a = s.cashAcc;
  final v = <String, dynamic>{};
  formSheet(ctx, s, s.t('cashN'), v, (c, setS) => [tf(v, 'b', s.t('cashQ'), number: true, min: 0, req: true, init: a != null ? '${(s.est(a) * 100).round() / 100}' : '0')], () {
    final b = parseAmount(v['b']);
    if (a != null) { a.b = b - (s.est(a) - a.b); } else { s.A.add(Acc(id: 'cash', kd: 'd', cash: true, b: b)); }
    s.changed();
    return null;
  });
}

void profileSheet(BuildContext ctx, AppState s, {bool edit = false}) {
  final has = (s.PF['n'] ?? '').isNotEmpty || (s.PF['e'] ?? '').isNotEmpty;
  if (!edit && has) {
    Widget row(String l, String? val) => (val == null || val.isEmpty) ? const SizedBox() : Padding(padding: const EdgeInsets.only(top: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [muted(ctx, l), Text(val, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))]));
    showModalBottomSheet(
      context: ctx,
      showDragHandle: true,
      builder: (c) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s.t('prof'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          row(s.t('pName'), s.PF['n']),
          row(s.t('pMail'), s.PF['e']),
          row(s.t('pPhone'), s.PF['p']),
          row(s.t('pBirth'), (s.PF['b'] ?? '').isEmpty ? null : s.ds(pd(s.PF['b']!), 'd MMMM yyyy')),
          const SizedBox(height: 20),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 48)), onPressed: () { Navigator.pop(c); profileSheet(ctx, s, edit: true); }, child: Text(s.t('edit'))),
          const SizedBox(height: 12),
          muted(c, s.t('pNote')),
        ]),
      ),
    );
    return;
  }
  final v = <String, dynamic>{'n': s.PF['n'] ?? '', 'e': s.PF['e'] ?? '', 'p': s.PF['p'] ?? '', 'b': s.PF['b'] ?? ''};
  formSheet(ctx, s, s.t('prof'), v, (c, setS) => [
    tf(v, 'n', s.t('pName'), req: true, max: 60),
    tf(v, 'e', s.t('pMail'), max: 80),
    tf(v, 'p', s.t('pPhone'), max: 20),
    dateField(c, s, v, 'b', s.t('pBirth'), setS, max: s.TD),
  ], () {
    final e = (v['e'] as String).trim();
    if (e.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) return s.t('pErr');
    s.PF['n'] = (v['n'] as String).trim();
    s.PF['e'] = e;
    s.PF['p'] = (v['p'] as String).trim();
    s.PF['b'] = v['b'];
    s.changed();
    return null;
  });
}

String? pinCheck(AppState s, String a, String b) => !RegExp(r'^\d{4}$').hasMatch(a) ? s.t('pinFmt') : a != b ? s.t('pinMis') : null;

void logoutSheet(BuildContext ctx, AppState s) {
  final np = s.pin == null;
  final v = <String, dynamic>{};
  formSheet(ctx, s, s.t('lgB'), v, (c, setS) => [
    Padding(padding: const EdgeInsets.only(top: 8), child: Text(s.t('lgQ'))),
    if (np) ...[
      Padding(padding: const EdgeInsets.only(top: 8), child: muted(c, s.t('pinH'))),
      tf(v, 'p1', s.t('pinNew'), req: true, max: 4, pass: true, intOnly: true),
      tf(v, 'p2', s.t('pinRe'), req: true, max: 4, pass: true, intOnly: true),
    ],
  ], () {
    if (np) {
      final m = pinCheck(s, v['p1'], v['p2']);
      if (m != null) return m;
      s.sp.setString(kPK, s.hp(v['p1']));
    }
    return s.logout() ? null : s.t('lgErr');
  }, ok: s.t('lgB'));
}

void changePin(BuildContext ctx, AppState s) {
  final v = <String, dynamic>{};
  formSheet(ctx, s, s.t('pinChg'), v, (c, setS) => [
    tf(v, 'p0', s.t('pinCur'), req: true, max: 4, pass: true, intOnly: true),
    tf(v, 'p1', s.t('pinNew'), req: true, max: 4, pass: true, intOnly: true),
    tf(v, 'p2', s.t('pinRe'), req: true, max: 4, pass: true, intOnly: true),
  ], () {
    if (s.hp(v['p0']) != s.pin) return s.t('pinBad');
    final m = pinCheck(s, v['p1'], v['p2']);
    if (m != null) return m;
    s.sp.setString(kPK, s.hp(v['p1']));
    snack(s.t('pinOk'));
    return null;
  });
}

/* ───────────── shell ───────────── */
const kTabs = ['home', 'cal', 'sim', 'goals', 'cards'];
const kTabIcons = [Icons.home_outlined, Icons.calendar_month_outlined, Icons.tune, Icons.flag_outlined, Icons.credit_card];

class Shell extends StatelessWidget {
  final AppState s;
  const Shell(this.s, {super.key});

  @override
  Widget build(BuildContext context) {
    if (s.out) return Scaffold(body: SafeArea(child: LoginScreen(s)));
    if (!s.tourSeen) {
      s.tourSeen = true;
      s.savePrefs();
      WidgetsBinding.instance.addPostFrameCallback((_) { if (context.mounted && !s.out) showTour(context, s); });
    }
    Widget body;
    switch (s.tab) {
      case 'home': body = ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100), children: homeView(context, s)); break;
      case 'cal': body = ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100), children: calView(context, s)); break;
      case 'cards': body = ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100), children: cardsView(context, s)); break;
      case 'goals': body = ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100), children: goalsView(context, s)); break;
      case 'set': body = ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100), children: settingsView(context, s)); break;
      default: body = SimScreen(s);
    }
    final fab = {'home': 'add', 'cal': 'add', 'cards': 'addC', 'goals': 'addG'}[s.tab];
    final idx = kTabs.indexOf(s.tab);
    return Scaffold(
      body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: body))),
      floatingActionButton: fab == null
          ? null
          : FloatingActionButton.extended(
          onPressed: () {
            switch (s.tab) {
              case 'cards': addCard(context, s); break;
              case 'goals': addGoal(context, s); break;
              default: addMov(context, s);
            }
          },
          icon: const Icon(Icons.add),
          label: Text(s.t(fab))),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      bottomNavigationBar: NavigationBar(
        selectedIndex: idx < 0 ? 0 : idx,
        indicatorColor: idx < 0 ? Colors.transparent : null,
        onDestinationSelected: (i) { s.tab = kTabs[i]; s.notifyListeners(); },
        destinations: [for (var i = 0; i < kTabs.length; i++) NavigationDestination(icon: Icon(kTabIcons[i]), label: s.t(kTabs[i]))],
      ),
    );
  }
}

/* ───────────── home ───────────── */
List<Widget> homeView(BuildContext c, AppState s) {
  final p = pal(c), pn = s.pendingClose(), q = s.dueSoon(), fr = s.A.isEmpty && s.R.isEmpty;
  final fn = (s.PF['n'] ?? '').trim().split(RegExp(r'\s+')).first;
  final steps = [(s.A.any((a) => a.kd == 'd' && !a.cash), 'ob2'), (s.A.any((a) => a.kd == 'c'), 'ob3'), (s.R.any((r) => r.typ == 'inc'), 'ob1')];
  final ca = s.cashAcc;
  return [
    Row(children: [
      Expanded(child: Text(fn.isNotEmpty ? s.tr('pHi', {'n': fn}) : s.t('hi'), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700))),
      IconButton(tooltip: s.t('addExpense'), icon: const Icon(Icons.add_circle_outline), onPressed: () => addMov(c, s)),
      IconButton(tooltip: s.t('set'), icon: const Icon(Icons.settings_outlined), onPressed: () { s.tab = 'set'; s.notifyListeners(); }),
    ]),
    if (s.off != 0) muted(c, s.tr('fday', {'d': s.ds(s.TD)})),
    if (!steps.every((e) => e.$1))
      card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s.t('obT'), style: const TextStyle(fontWeight: FontWeight.w700)),
        muted(c, s.t('obH')),
        for (var i = 0; i < steps.length; i++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${steps[i].$1 ? '✓ ' : ''}${s.t(steps[i].$2)}'),
            trailing: steps[i].$1 ? muted(c, s.t('done')) : OutlinedButton(onPressed: () => [() => addCard(c, s), () => addCard(c, s, kd: 'c'), () => addMov(c, s, ty: 'inc', fr: 'weekly')][i](), child: Text(s.t('addB'))),
          ),
      ]), border: p.pri),
    if (!fr)
      card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        muted(c, s.t('have')),
        big(s.fmt(s.bal(s.TD))),
        if (ca != null) muted(c, '${s.t('inCards')} ${s.fmt(s.bal(s.TD) - s.est(ca))} · ${s.t('cashN')} ${s.fmt(s.est(ca))}'),
        muted(c, s.t('est')),
      ])),
    if (!fr)
      card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        muted(c, s.t('can')),
        big(s.fmt(s.safe(s.TD) < 0 ? 0 : s.safe(s.TD)), color: p.pos),
        muted(c, s.t('why')),
        const SizedBox(height: 8),
        muted(c, s.t('breakdownTitle')),
        for (final e in s.upcoming(12).where((e) => e.$1 <= s.TD + 6 && (e.$2.typ == 'exp' || e.$2.typ == 'due')))
          Padding(padding: const EdgeInsets.only(top: 4), child: Row(children: [const Icon(Icons.remove_circle_outline, size: 16), const SizedBox(width: 6), Expanded(child: Text('${s.ds(e.$1)} · ${s.nm(e.$2)}')), Text('−${s.fmt(e.$2.amt)}')])),
        const SizedBox(height: 6),
        muted(c, s.t('cashExcluded')),
      ]), bg: p.gt, border: p.pos),
    card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(s.t('cashN'), style: const TextStyle(fontWeight: FontWeight.w700)),
      if (ca != null) big(s.fmt(s.est(ca))),
      muted(c, s.t('cashH')),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: () => cashSheet(c, s), child: Text(s.t(ca != null ? 'cashUp' : 'cashAdd'))),
    ])),
    if (q != null) card(c, Text(s.tr('reminderBan', {'name': q.r.cc != null ? s.an(q.r.cc) : s.nm(q.r), 'a': s.fmt(q.r.amt), 'r': s.rel(q.du - s.TD)}), style: const TextStyle(fontWeight: FontWeight.w700)), border: p.cau),
    if (pn != null)
      card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s.tr('clBan', {'c': s.an(pn.r.cc), 'r': s.rel(pn.lc - s.TD)}), style: const TextStyle(fontWeight: FontWeight.w700)),
        muted(c, s.tr('clAsk', {'d': s.ds(pn.du)})),
        const SizedBox(height: 8),
        FilledButton(onPressed: () => paySheet(c, s, pn.r.cc!), child: Text(s.t('payB'))),
      ]), bg: p.tint, border: p.pri),
    h2(s.t('up')),
    ...upcomingList(c, s),
    if (s.A.any((a) => a.kd == 'd')) ...[
      h2(s.t('quick')),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final qk in kQuick)
          OutlinedButton(
            onPressed: () {
              final r = Rec(k: qk.$1, typ: 'exp', amt: qk.$2, f: 'once', s: s.TD, ac: s.dA(), pl: false, cat: qk.$3);
              final m = '${s.t('addedExp')}: ${s.t(qk.$1)} ${s.fmt(qk.$2)}';
              s.R.add(r);
              s.lastSavedDay = r.s; s.lastSavedAt = DateTime.now();
              s.changed();
              snack(m, label: s.t('undo'), secs: 8, onTap: () { s.R.remove(r); s.changed(); });
            },
            child: Text('+ ${s.t(qk.$1)} ${s.fmt(qk.$2)}'),
          ),
      ]),
    ],
    const SizedBox(height: 20),
    card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s.t('tipT'), style: const TextStyle(fontWeight: FontWeight.w700)), Text(s.t('tip'))])),
  ];
}

/* ───────────── calendar ───────────── */
void calStep(AppState s, int d) {
  if (s.cv == 'month') {
    final f = fd(s.cd);
    s.cd = dn(DateTime(f.year, f.month + d, 1));
  } else {
    s.cd += d * (s.cv == 'week' ? 7 : 1);
  }
  s.notifyListeners();
}

List<Widget> calView(BuildContext c, AppState s) {
  final p = pal(c), v = s.cv, d = s.cd, f = fd(d);
  bool visible(Rec e) => e.typ == 'inc' ? s.showIncome : s.showExpenses && (e.cat == null || s.showCategories.contains(e.cat));
  late String title;
  final b = <Widget>[];
  if (v == 'week') {
    title = '${s.ds(d)} – ${s.ds(d + 6)}';
    for (var i = 0; i < 7; i++) {
      final n = d + i;
      final events = s.evs(n).where(visible).toList();
      b.add(Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: n == s.TD ? p.tint : p.sf, borderRadius: BorderRadius.circular(14), border: Border.all(color: n == s.TD ? p.pri : p.ln, width: n == s.TD ? 2 : 1)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s.ds(n, 'EEEE'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)), muted(c, s.ds(n, 'd MMM'))])),
            Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), decoration: BoxDecoration(color: p.bg, borderRadius: BorderRadius.circular(20)), child: Text('${s.fmt(s.bal(n))}', style: const TextStyle(fontWeight: FontWeight.w700))),
          ]),
          if (events.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final e in events) evRow(c, s, e, n),
          ],
        ]),
      ));
    }
  } else if (v == 'day') {
    title = s.ds(d, 'EEEE, d MMMM');
    b.add(card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [muted(c, s.t('bal')), big(s.fmt(s.bal(d)))])));
    final l = s.evs(d);
    final filtered = l.where(visible).toList();
    b.addAll(filtered.isEmpty ? [muted(c, s.t('none'))] : filtered.map((e) => evRow(c, s, e, d)));
  } else {
    title = DateFormat('MMMM yyyy', s.loc).format(f);
    final first = dn(DateTime(f.year, f.month, 1)), off = (fd(first).weekday - 1) % 7, len = DateTime(f.year, f.month + 1, 0).day;
    final m0 = dn(DateTime(2024, 1, 1));
    b.add(GridView.count(
      crossAxisCount: 7, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 4, crossAxisSpacing: 4,
      children: [
        for (var i = 0; i < 7; i++) Center(child: ExcludeSemantics(child: Text(DateFormat('EEEEE', s.loc).format(fd(m0 + i)), style: const TextStyle(fontWeight: FontWeight.w700)))),
        for (var i = 0; i < off; i++) const SizedBox(),
        for (var i = 1; i <= len; i++)
          Builder(builder: (_) {
            final n = first + i - 1, dayEvents = s.evs(n).where(visible).toList(), cnt = dayEvents.length;
            final hasIncome = dayEvents.any((e) => e.typ == 'inc');
            final hasExpense = dayEvents.any((e) => e.typ == 'exp' || e.typ == 'due');
            return Semantics(
              button: true,
              label: '${s.ds(n, 'EEEE, d MMMM')}${cnt > 0 ? ', $cnt ${s.t('ev')}' : ''}',
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () { s.cd = n; s.notifyListeners(); },
                child: Container(
                    decoration: BoxDecoration(color: n == s.lastSavedDay && s.lastSavedAt != null && DateTime.now().difference(s.lastSavedAt!).inSeconds < 4 ? p.gt : n == s.cd ? p.tint : p.sf, borderRadius: BorderRadius.circular(10), border: Border.all(color: n == s.cd ? p.pri : n == s.TD ? p.pos : p.ln, width: n == s.cd || n == s.TD ? 2 : 1)),
                  child: Stack(alignment: Alignment.center, children: [
                    Text('$i', style: TextStyle(fontWeight: n == s.TD || n == s.cd ? FontWeight.w700 : null)),
                    if (cnt > 0) Positioned(bottom: 5, child: Row(mainAxisSize: MainAxisSize.min, children: [if (hasIncome) Container(width: 6, height: 6, decoration: BoxDecoration(color: Color(s.incomeColorValue), shape: BoxShape.circle)), if (hasIncome && hasExpense) const SizedBox(width: 3), if (hasExpense) Container(width: 6, height: 6, decoration: BoxDecoration(color: Color(s.expenseColorValue), shape: BoxShape.circle))])),
                  ]),
                ),
              ),
            );
          }),
      ],
    ));
  }
  return [
    h1(s.t('cal')),
    SegmentedButton<String>(
      segments: [
        ButtonSegment(value: 'day', label: Text(s.t('vd'))),
        ButtonSegment(value: 'week', label: Text(s.t('vw'))),
        ButtonSegment(value: 'month', label: Text(s.t('vm'))),
      ],
      selected: {v},
      onSelectionChanged: (x) { s.cv = x.first; s.notifyListeners(); },
    ),
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        IconButton.outlined(tooltip: s.t('prev'), icon: const Icon(Icons.chevron_left), onPressed: () => calStep(s, -1)),
        Expanded(child: Text(title, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
        IconButton.outlined(tooltip: s.t('next'), icon: const Icon(Icons.chevron_right), onPressed: () => calStep(s, 1)),
      ]),
    ),
    Align(alignment: Alignment.centerLeft, child: FilledButton.icon(onPressed: () { s.cd = s.TD; s.notifyListeners(); }, icon: const Icon(Icons.today), label: Text(s.t('today')))),
    Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 12, children: [Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.south_west_rounded, size: 17, color: Color(s.incomeColorValue)), const SizedBox(width: 4), Text(s.t('incomeLegend'))]), Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.north_east_rounded, size: 17, color: Color(s.expenseColorValue)), const SizedBox(width: 4), Text(s.t('expenseLegend'))])])),
    Wrap(spacing: 8, children: [
      FilterChip(label: Text(s.t('incomeLegend')), selected: s.showIncome, onSelected: (v) { s.showIncome = v; s.notifyListeners(); }),
      FilterChip(label: Text(s.t('expenseLegend')), selected: s.showExpenses, onSelected: (v) { s.showExpenses = v; s.notifyListeners(); }),
      for (final category in kCats) FilterChip(label: Text(s.t(category)), selected: s.showCategories.contains(category), onSelected: (v) { if (v) { s.showCategories.add(category); } else { s.showCategories.remove(category); } s.notifyListeners(); }),
    ]),
    const SizedBox(height: 8),
    if (v == 'month') ...[
      ...b,
      h2(s.tr('daySummary', {'d': s.ds(s.cd, 'EEEE, d MMMM')})),
      muted(c, '${s.t('bal')}: ${s.fmt(s.bal(s.cd))}'),
      ...(s.evs(s.cd).where(visible).isEmpty ? [muted(c, s.t('none'))] : s.evs(s.cd).where(visible).map((e) => evRow(c, s, e, s.cd))),
    ] else ...b,
  ];
}

/* ───────────── cards ───────────── */
Future<void> deleteAcc(BuildContext c, AppState s, Acc a) async {
  final ok = await confirm(c, s, s.t('cardDel'), s.t('cardDelQ'), s.t('cardDel'));
  if (!ok) return;
  s.R.removeWhere((r) => r.ac == a.id || r.cc == a.id);
  s.A.remove(a);
  s.changed();
  snack(s.t('cardDelOk'));
}

List<Widget> cardsView(BuildContext c, AppState s) {
  final l = s.A.where((a) => !a.cash).toList();
  return [
    h1(s.t('cards')),
    for (final a in l)
      card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('${s.t(a.kd == 'd' ? 'debit' : 'credit')} · ${a.n} ••${a.num}', style: const TextStyle(fontWeight: FontWeight.w700))),
          IconButton(tooltip: s.t('cardDel'), icon: const Icon(Icons.delete_outline), onPressed: () => deleteAcc(c, s, a)),
        ]),
        big(s.fmt(s.est(a))),
        muted(c, s.t(a.kd == 'd' ? 'est2' : 'availC')),
        if (a.kd == 'c') muted(c, s.tr('cd', {'a': '${a.cl}', 'b': '${a.du}'})),
      ])),
    if (l.isEmpty) Text(s.t('noCard')),
    muted(c, s.t('priv')),
  ];
}
/* ───────────── goals ───────────── */
List<Widget> goalsView(BuildContext c, AppState s) {
  final p = pal(c);
  return [
    h1(s.t('goals')),
    if (s.G.isEmpty) Text(s.t('noGoal')),
    for (final g in s.G)
      Builder(builder: (_) {
        final pc = g.amt <= 0 ? 0 : (g.sv / g.amt * 100).round().clamp(0, 100);
        final ti = g.p == 'by' ? s.tr('gby', {'a': s.fmt(g.amt), 'd': s.ds(g.dt!, 'd MMMM yyyy')}) : s.tr('g${g.p}', {'a': s.fmt(g.amt)});
        return card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ti, style: const TextStyle(fontWeight: FontWeight.w700)),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Semantics(
              label: ti, value: '$pc%',
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: pc / 100),
                duration: s.mo == 'reduce' ? Duration.zero : const Duration(milliseconds: 700),
                builder: (_, v, _) => ClipRRect(borderRadius: BorderRadius.circular(7), child: LinearProgressIndicator(value: v, minHeight: 14, color: p.pos, backgroundColor: p.ln)),
              ),
            ),
          ),
          muted(c, '$pc% · ${s.tr('of', {'a': s.fmt(g.sv), 'b': s.fmt(g.amt)})}'),
          Text(s.t(pc >= 100 ? 'g2' : pc > 0 ? 'g1' : 'g0')),
          if (g.p == 'by' && g.dt! > s.TD && pc < 100)
            muted(c, s.tr('gpw', {'a': s.fmt(((g.amt - g.sv) / ((g.dt! - s.TD) / 7).ceil()).ceil())})),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => savingsSheet(c, s, g), child: Text(s.t('plus'))),
        ]));
      }),
  ];
}
/* ───────────── simulate ───────────── */
class SimScreen extends StatefulWidget {
  final AppState s;
  const SimScreen(this.s, {super.key});
  @override
  State<SimScreen> createState() => _SimState();
}

class _SimState extends State<SimScreen> {
  final nameC = TextEditingController(), amtC = TextEditingController();
  String cat = 'food', ac = '';
  AppState get s => widget.s;

  @override
  void dispose() { nameC.dispose(); amtC.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final c = context, p = pal(c), d = s.sd;
    final tot = s.sl.fold(0.0, (a, x) => a + x.amt), sf = s.safe(d);
    final cashTot = s.sl.where((x) => s.acc(x.ac).kd != 'c').fold(0.0, (a, x) => a + x.amt);
    final creditItems = s.sl.where((x) => s.acc(x.ac).kd == 'c').toList();
    final items = s.accItems();
    if (!items.any((e) => e.$1 == ac)) {
      ac = items.isNotEmpty ? items.first.$1 : '';
    }
    Widget res = muted(c, s.t('empty'));
    if (tot > 0) {
      final a = sf - cashTot;
      var td = d;
      for (var i = 0; i < 7; i++) { if (s.bal(d + i) - cashTot - s.reserve < 0) { td = d + i; break; } }
      res = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(liveRegion: true, child: Text(a >= 0 ? '✓ ${s.tr('ok', {'a': s.fmt(a)})}' : '● ${s.tr('tight', {'d': s.ds(td), 'a': s.fmt(sf < 0 ? 0 : sf)})}', style: const TextStyle(fontWeight: FontWeight.w700))),
        if (creditItems.isNotEmpty) ...[
          h2(s.t('simCreditTitle')),
          for (final item in creditItems)
            Padding(padding: const EdgeInsets.only(top: 4), child: Row(children: [const Icon(Icons.credit_card_outlined, size: 18), const SizedBox(width: 6), Expanded(child: Text('${item.nm} · ${s.an(item.ac)}')), Text(s.fmt(item.amt), style: TextStyle(color: Color(s.expenseColorValue), fontWeight: FontWeight.w600))])),
        ],
        for (var i = 0; i < 7; i++)
          Builder(builder: (_) {
            final day = d + i;
            final planned = s.evs(day).where((e) => e.typ == 'exp' || e.typ == 'due' || e.typ == 'inc').toList();
            return Container(
              margin: const EdgeInsets.symmetric(vertical: 5),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: p.sf, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.ln)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(s.ds(day, 'EEEE, d MMM'), style: const TextStyle(fontWeight: FontWeight.w700))),
                  Text('${s.fmt(s.bal(day))}  →  ', style: TextStyle(color: p.mut)),
                  Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), decoration: BoxDecoration(color: const Color(0xFFDCEBFA), border: Border.all(color: p.simd, width: 1.5), borderRadius: BorderRadius.circular(10)), child: Text(s.fmt(s.bal(day) - cashTot - s.reserve), style: const TextStyle(color: Color(0xFF17324D), fontWeight: FontWeight.w700))),
                ]),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.only(left: 10, top: 6, bottom: 6),
                  decoration: BoxDecoration(border: Border(left: BorderSide(color: p.ln, width: 2))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.t('plannedForDay'), style: TextStyle(color: p.mut, fontSize: 12, fontWeight: FontWeight.w600)),
                    if (planned.isEmpty) Padding(padding: const EdgeInsets.only(top: 5), child: muted(c, s.t('none'))),
                    for (final e in planned)
                      Padding(padding: const EdgeInsets.only(top: 5), child: Row(children: [
                        Icon(e.typ == 'inc' ? Icons.south_west_rounded : Icons.north_east_rounded, size: 17, color: e.typ == 'inc' ? Color(s.incomeColorValue) : Color(s.expenseColorValue)),
                        const SizedBox(width: 6),
                        Expanded(child: Text(s.nm(e), overflow: TextOverflow.ellipsis)),
                        Text(e.amt == 0 ? s.t('pend') : '${e.typ == 'inc' ? '+' : '−'}${s.fmt(e.amt)}', style: TextStyle(color: e.typ == 'inc' ? Color(s.incomeColorValue) : Color(s.expenseColorValue), fontWeight: FontWeight.w600)),
                      ])),
                  ]),
                ),
              ]),
            );
          }),
      ]);
    }
    return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100), children: [
      h1(s.t('sim')),
      const SizedBox(height: 12),
      card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [muted(c, s.t('have')), big(s.fmt(s.bal(d)))])),
      OutlinedButton.icon(
        onPressed: () async {
          final r = await showDatePicker(context: c, initialDate: fd(d), firstDate: fd(s.TD - 3650), lastDate: fd(s.TD + 3650));
          if (r != null) { s.sd = dn(r); s.notifyListeners(); }
        },
        icon: const Icon(Icons.calendar_today_outlined),
        label: Text('${s.t('sday')}: ${s.ds(d, 'd MMMM yyyy')}'),
      ),
      const SizedBox(height: 12),
      if (s.R.isEmpty) muted(c, s.t('simNo')),
      h2(s.t('plan')),
      TextField(controller: nameC, maxLength: 40, decoration: InputDecoration(labelText: s.t('nmL'), counterText: '')),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: TextField(controller: amtC, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))], decoration: InputDecoration(labelText: s.t('amt'), hintText: s.t('amountExample')))),
        const SizedBox(width: 8),
        Expanded(child: DropdownButtonFormField<String>(initialValue: cat, isExpanded: true, decoration: InputDecoration(labelText: s.t('cat')), items: [for (final k in kCats) DropdownMenuItem(value: k, child: Text(s.t(k)))], onChanged: (x) => setState(() => cat = x!))),
      ]),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: items.any((e) => e.$1 == ac) ? ac : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: s.t('acc')),
        items: [
          for (final e in items)
            DropdownMenuItem(
              value: e.$1,
              child: Text(e.$2, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (x) {
          if (x != null) setState(() => ac = x);
        },
      ),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: () {
          final v = double.tryParse(amtC.text.trim().replaceAll(',', '')) ?? 0, n = nameC.text.trim();
          if (n.isEmpty || v <= 0) return;
          s.sl.add(SimItem(v, cat, n, ac));
          nameC.clear(); amtC.clear();
          s.notifyListeners();
        },
        child: Text(s.t('addS')),
      ),
      const SizedBox(height: 8),
      for (var i = 0; i < s.sl.length; i++)
        Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: p.sf, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.ln)),
          child: Row(children: [
            Expanded(child: Text('${s.t('simd')} · ${s.sl[i].nm} · ${s.t(s.sl[i].cat)} · ${s.an(s.sl[i].ac)} ${s.fmt(s.sl[i].amt)}')),
            OutlinedButton(onPressed: () { s.sl.removeAt(i); s.notifyListeners(); }, child: Text(s.t('rm'))),
          ]),
        ),
      const SizedBox(height: 8),
      card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [res, const SizedBox(height: 8), muted(c, s.t('note'))])),
      if (s.sl.isNotEmpty)
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 48)),
          onPressed: () async {
            final l = List<SimItem>.from(s.sl);
            final ok = await confirm(c, s, s.t('applyB'), s.tr('applyQ', {'n': '${l.length}', 'a': s.fmt(tot), 'd': s.ds(d, 'd MMMM')}), s.t('applyC'));
            if (!ok) return;
            final rs = l.map((x) => Rec(t: x.nm, typ: 'exp', amt: x.amt, f: 'once', s: d, ac: x.ac.isEmpty ? s.dA() : x.ac, pl: false, cat: x.cat)).toList();
            s.R.addAll(rs);
            for (final r in rs) { s.applyPast(r, 1); }
            s.sl = [];
            s.changed();
            snack(s.t('applyOk'), label: s.t('undo'), secs: 8, onTap: () { for (final r in rs) { s.applyPast(r, -1); s.R.remove(r); } s.changed(); });
          },
          child: Text(s.t('applyB')),
        ),
    ]);
  }
}

/* ───────────── settings ───────────── */
Future<void> showTour(BuildContext context, AppState s) async {
  final pages = [
    ('home', Icons.home_outlined), ('cal', Icons.calendar_month_outlined),
    ('sim', Icons.tune), ('goals', Icons.flag_outlined), ('cards', Icons.credit_card),
  ];
  var page = 0;
  await showDialog<void>(context: context, builder: (dialogContext) => StatefulBuilder(builder: (dialogContext, setPage) => AlertDialog(
    title: Text(s.t('tourTitle')),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(pages[page].$2, size: 36, color: pal(dialogContext).pri),
      const SizedBox(height: 8),
      Text(s.t(pages[page].$1), style: const TextStyle(fontWeight: FontWeight.w700)),
      Text(s.t('tour${pages[page].$1.substring(0, 1).toUpperCase()}${pages[page].$1.substring(1)}')),
      const SizedBox(height: 12),
      Text('${page + 1} / ${pages.length}'),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(s.t('skip'))),
      if (page > 0) TextButton(onPressed: () => setPage(() => page--), child: Text(s.t('prev'))),
      FilledButton(onPressed: () { if (page == pages.length - 1) { Navigator.pop(dialogContext); } else { setPage(() => page++); } }, child: Text(s.t(page == pages.length - 1 ? 'close' : 'next'))),
    ],
  )));
}

List<Widget> settingsView(BuildContext c, AppState s) {
  final p = pal(c);
  final has = (s.PF['n'] ?? '').isNotEmpty || (s.PF['e'] ?? '').isNotEmpty;
  Widget sel(String label, String val, List<(String, String)> items, void Function(String) on) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: DropdownButtonFormField<String>(initialValue: val, isExpanded: true, decoration: InputDecoration(labelText: label), items: [for (final e in items) DropdownMenuItem(value: e.$1, child: Text(e.$2))], onChanged: (x) { if (x != null) { on(x); s.savePrefs(); s.notifyListeners(); } }),
  );
  final initial = (s.PF['n'] ?? '').trim();
  return [
    Row(children: [IconButton(tooltip: s.t('back'), icon: const Icon(Icons.chevron_left), onPressed: () { s.tab = 'home'; s.notifyListeners(); }), Text(s.t('set'), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700))]),
    const SizedBox(height: 12),
    InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => profileSheet(c, s),
      child: card(c, Row(children: [
        CircleAvatar(backgroundColor: p.tint, foregroundColor: p.pri, child: initial.isNotEmpty ? Text(initial[0].toUpperCase()) : const Icon(Icons.person_outline)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(has ? ((s.PF['n'] ?? '').isNotEmpty ? s.PF['n']! : s.PF['e']!) : s.t('addUser'), style: const TextStyle(fontWeight: FontWeight.w700)),
          if (has && (s.PF['n'] ?? '').isNotEmpty && (s.PF['e'] ?? '').isNotEmpty) muted(c, s.PF['e']!),
          if (!has) muted(c, s.t('addUserH')),
        ])),
        const Icon(Icons.chevron_right),
      ])),
    ),
    OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 48)), onPressed: () => logoutSheet(c, s), child: Text(s.t('lgB'))),
    if (s.pin != null) ...[const SizedBox(height: 12), OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 48)), onPressed: () => changePin(c, s), child: Text(s.t('pinChg')))],
    const SizedBox(height: 12),
    sel(s.t('slang'), s.lang, [('auto', s.t('auto')), ('es', 'Español'), ('en', 'English')], (v) => s.lang = v),
    sel(s.t('stext'), '${s.ts}', [('100', s.t('s1')), ('125', s.t('s2')), ('150', s.t('s3'))], (v) => s.ts = int.parse(v)),
    sel(s.t('stheme'), s.th, [('system', s.t('auto')), ('light', s.t('light')), ('dark', s.t('dark'))], (v) => s.th = v),
    sel(s.t('smot'), s.mo, [('system', s.t('auto')), ('reduce', s.t('reduce'))], (v) => s.mo = v),
    sel(s.t('srem'), '${s.rem}', [('0', s.t('off')), ('1', s.t('d1')), ('3', s.t('d3')), ('5', s.t('d5'))], (v) => s.rem = int.parse(v)),
    TextFormField(
      initialValue: s.reserve == 0 ? '' : '${s.reserve}',
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
      decoration: InputDecoration(labelText: s.t('reserve'), helperText: s.t('reserveHint')),
      onChanged: (v) { final n = double.tryParse(v.replaceAll(',', '')); if (n != null && n >= 0) { s.reserve = n; s.savePrefs(); s.notifyListeners(); } },
    ),
    h2(s.t('entryColors')),
    for (final setting in [('incomeColor', s.t('incomeLegend')), ('expenseColor', s.t('expenseLegend'))])
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<int>(
          initialValue: setting.$1 == 'incomeColor' ? s.incomeColorValue : s.expenseColorValue,
          isExpanded: true,
          decoration: InputDecoration(labelText: setting.$2),
          items: [
            for (final entry in basicEntryColors.entries)
              DropdownMenuItem(
                value: entry.key,
                child: Row(children: [
                  Container(width: 18, height: 18, decoration: BoxDecoration(color: entry.value, shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Text('#${entry.key.toRadixString(16).substring(2).toUpperCase()}'),
                ]),
              ),
          ],
          onChanged: (value) {
            if (value != null) {
              if (setting.$1 == 'incomeColor') {
                s.incomeColorValue = value;
              } else {
                s.expenseColorValue = value;
              }
              s.savePrefs();
              s.notifyListeners();
            }
          },
        ),
      ),
    h2(s.t('categoryColors')),
    for (final k in kCats)
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<int>(
          initialValue: s.catColors[k] ?? _categoryColors[k]!,
          isExpanded: true,
          decoration: InputDecoration(labelText: s.t(k)),
          items: [
            for (final color in _colorChoices.keys)
              DropdownMenuItem(
                value: color,
                child: Row(children: [
                  Container(width: 16, height: 16, decoration: BoxDecoration(color: Color(color), shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Text('#${color.toRadixString(16).substring(2).toUpperCase()}'),
                ]),
              ),
          ],
          onChanged: (color) {
            if (color != null) {
              s.catColors[k] = color;
              s.savePrefs();
              s.notifyListeners();
            }
          },
        ),
      ),
    OutlinedButton.icon(onPressed: () => showTour(c, s), icon: const Icon(Icons.help_outline), label: Text(s.t('tourTitle'))),
    card(c, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s.t('sample'), style: const TextStyle(fontWeight: FontWeight.w700)), Text(s.t('sampleT')), big(s.fmt(1234.5))])),
    muted(c, s.t('setNote')),
    ExpansionTile(
      title: Text(s.t('fac'), style: const TextStyle(fontWeight: FontWeight.w600)),
      tilePadding: EdgeInsets.zero,
      childrenPadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        muted(c, s.t('facH')),
        const SizedBox(height: 12),
        InkWell(
          onTap: () async {
            final r = await showDatePicker(context: c, initialDate: fd(s.TD), firstDate: fd(s.TD), lastDate: fd(s.TD + 3650));
            if (r == null) return;
            final n = dn(r);
            if (n > s.TD) {
              s.off += n - s.TD;
              s.roll(n);
              s.savePrefs();
              s.changed();
              snack(s.tr('dateOk', {'d': s.ds(s.TD)}));
            }
          },
          child: InputDecorator(decoration: InputDecoration(labelText: s.t('fdate'), suffixIcon: const Icon(Icons.calendar_today_outlined)), child: Text(iso(s.TD))),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(onPressed: () async { if (await confirm(c, s, s.t('smp'), s.t('smpQ'), s.t('smp'))) { s.sample(); s.changed(); snack(s.t('smpOk')); } }, child: Text(s.t('smp'))),
          OutlinedButton(onPressed: () async { if (await confirm(c, s, s.t('del'), s.t('delQ'), s.t('del'))) { s.wipe(); s.changed(); snack(s.t('delOk')); } }, child: Text(s.t('del'))),
        ]),
      ],
    ),
  ];
}

/* ───────────── login (after logout) ───────────── */
class LoginScreen extends StatefulWidget {
  final AppState s;
  const LoginScreen(this.s, {super.key});
  @override
  State<LoginScreen> createState() => _LoginState();
}

class _LoginState extends State<LoginScreen> {
  final pinC = TextEditingController();
  String? err;
  int fails = 0;
  DateTime lockT = DateTime.fromMillisecondsSinceEpoch(0);
  AppState get s => widget.s;

  void submit() {
    if (s.pin != null) {
      if (DateTime.now().isBefore(lockT)) { setState(() => err = s.t('pinLock')); return; }
      if (s.hp(pinC.text) != s.pin) {
        fails++;
        pinC.clear();
        setState(() {
          if (fails >= 5) { fails = 0; lockT = DateTime.now().add(const Duration(seconds: 30)); err = s.t('pinLock'); } else { err = s.t('pinBad'); }
        });
        return;
      }
    }
    fails = 0;
    s.login();
    snack(s.t('lgOk'));
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context), n = (s.backup()?['d']?['pf']?['n'] ?? '') as String;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: ListView(padding: const EdgeInsets.all(16), shrinkWrap: true, children: [
          const SizedBox(height: 32),
          h1(s.t('lgT')),
          muted(context, s.t('lgH')),
          if (s.pin != null) ...[
            const SizedBox(height: 16),
            TextField(controller: pinC, obscureText: true, maxLength: 4, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: InputDecoration(labelText: s.t('pinLbl'), counterText: ''), onSubmitted: (_) => submit()),
            if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: TextStyle(color: p.cau, fontWeight: FontWeight.w600))),
          ],
          const SizedBox(height: 20),
          FilledButton(onPressed: submit, child: Text(n.isNotEmpty ? s.tr('lgIn', {'n': n}) : s.t('lgInG'))),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () async { if (await confirm(context, s, s.t('lgNew'), s.t('lgNewQ'), s.t('lgNew'))) s.startOver(); },
            child: Text(s.t('lgNew')),
          ),
        ]),
      ),
    );
  }
}
