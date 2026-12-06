import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as m;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// المحتوى (tracks.json والصوتيات) يُقرأ من الموقع، فتضيف مقاطع جديدة دون تحديث التطبيق.
const site = 'https://almanasa-portal11.github.io/Osama-Alwaaedh/';
const pals = <List<int>>[
  [0xFF7A1F2B, 0xFFD4AF6A, 0xFFF1D9A0, 0xFF130D0C],
  [0xFF0F5F52, 0xFFD4AF6A, 0xFF8FE3CF, 0xFF07151A],
  [0xFF1E3A8A, 0xFFAAB8D6, 0xFFE2E8F5, 0xFF0A0F1F],
  [0xFF6B2150, 0xFFE8A0BF, 0xFFFFD3E3, 0xFF170C14],
  [0xFF9A4A12, 0xFFE9A35B, 0xFFFFD9A8, 0xFF170F08],
  [0xFF0E6370, 0xFF6FD3D9, 0xFFC5F4F2, 0xFF061519],
  [0xFF3B2F8F, 0xFFB6A6FF, 0xFFE1D9FF, 0xFF0E0B22],
  [0xFF4B5A1C, 0xFFD9CF8F, 0xFFF4EFC9, 0xFF10130A],
];
List<Color> pal(int i) => [for (final v in pals[i]) Color(v)];
Color a(Color c, double o) => c.withAlpha((o * 255).round());
int hash(String s) { var h = 0; for (final c in s.codeUnits) { h = (h * 31 + c) & 0xFFFFFFFF; } return h; }
String ar(String s) => s.replaceAll('.', '٫').replaceAllMapped(RegExp(r'\d'), (x) => String.fromCharCode(0x0660 + int.parse(x[0]!)));
String fmt(Duration d) => ar('${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}');

/// نظام الخطوط: رقعة للعناوين الكبرى، أميري للقصائد، أميري القرآن للتلاوات، ريم كوفي للأزرار
TextStyle disp(double z, {Color? c}) => GoogleFonts.arefRuqaa(fontSize: z, fontWeight: FontWeight.w700, color: c, height: 1.4);
TextStyle ttl(double z, {Color? c, bool q = false}) => q
    ? GoogleFonts.amiriQuran(fontSize: z, color: c, height: 1.8)
    : GoogleFonts.amiri(fontSize: z, fontWeight: FontWeight.w700, color: c, height: 1.5);
TextStyle ui(double z, {Color? c, FontWeight w = FontWeight.w500}) => GoogleFonts.reemKufi(fontSize: z, fontWeight: w, color: c);
TextStyle bod(double z, {Color? c}) => GoogleFonts.amiri(fontSize: z, color: c, height: 1.6);

class Track {
  final String cat, title, note, src;
  final int? pal;
  Track(Map j) : cat = j['cat'] ?? '', title = j['title'] ?? '', note = j['note'] ?? '', src = j['src'] ?? '', pal = j['pal'];
  String get url => Uri.parse(site).resolve(src).toString();
  int get pi => cat == 'quran' ? 1 : (pal ?? hash(src) % 8); // لوحة ألوان خاصة بكل قصيدة
  int get stars => 6 + hash(title) % 7; // نجمة بعدد رؤوس خاص بكل قصيدة
}

final msg = GlobalKey<ScaffoldMessengerState>();
void toast(String s) => msg.currentState?.showSnackBar(SnackBar(content: Text(s, style: ui(14))));

class Ctl extends ChangeNotifier {
  final player = AudioPlayer();
  List<Track> all = [], queue = [];
  int idx = -1;
  String tab = 'all', q = '';
  Set<String> favs = {}, dl = {};
  Map<String, double> prog = {};
  bool loading = true, failed = false;
  int vz = 0, sleepMin = 0, _saved = 0;
  double speed = 1;
  Timer? sleepT;
  late SharedPreferences sp;
  late Directory dir;

  Track? get cur => idx >= 0 && idx < queue.length ? queue[idx] : null;
  int get pi => cur?.pi ?? (tab == 'quran' ? 1 : 0);
  File file(Track t) => File('${dir.path}/${hash(t.src)}.mp3');
  List<Track> get view => all.where((t) => (tab == 'all' || (tab == 'fav' ? favs.contains(t.src) : t.cat == tab)) && (q.isEmpty || '${t.title} ${t.note}'.contains(q))).toList();
  void setTab(String t) { tab = t; notifyListeners(); }
  void setQ(String s) { q = s.trim(); notifyListeners(); }

  Future<void> init() async {
    Permission.notification.request();
    sp = await SharedPreferences.getInstance();
    dir = Directory('${(await getApplicationDocumentsDirectory()).path}/audio')..createSync(recursive: true);
    favs = (sp.getStringList('fav') ?? []).toSet();
    player.currentIndexStream.listen((i) { if (i != null) { idx = i; notifyListeners(); } });
    player.positionStream.listen((p) {
      final n = DateTime.now().millisecondsSinceEpoch;
      if (cur != null && n - _saved > 4000) { _saved = n; sp.setString('last', jsonEncode({'src': cur!.src, 'pos': p.inMilliseconds})); }
    });
    await load();
    await restore();
  }

  Future<void> load() async {
    loading = true; failed = false; notifyListeners();
    String? body;
    try {
      final r = await http.get(Uri.parse('${site}tracks.json')).timeout(const Duration(seconds: 10));
      body = utf8.decode(r.bodyBytes);
      await sp.setString('tracks', body);
    } catch (_) { body = sp.getString('tracks'); }
    if (body == null) { failed = true; } else {
      all = (jsonDecode(body) as List).map((j) => Track(j)).where((t) => t.src.isNotEmpty).toList();
      dl = all.where((t) => file(t).existsSync()).map((t) => t.src).toSet();
    }
    loading = false; notifyListeners();
  }

  Future<void> restore() async {
    final r = sp.getString('last');
    if (r == null || all.isEmpty) return;
    try {
      final j = jsonDecode(r), t = all.firstWhere((x) => x.src == j['src']);
      queue = all; idx = all.indexOf(t); notifyListeners();
      await player.setAudioSource(ConcatenatingAudioSource(children: [for (final x in all) source(x)]), initialIndex: idx, initialPosition: Duration(milliseconds: j['pos'] ?? 0));
    } catch (_) {}
  }

  void nextViz() { vz = (vz + 1) % 3; notifyListeners(); }
  void cycleSpeed() { const o = [1.0, 1.25, 1.5, .75]; speed = o[(o.indexOf(speed) + 1) % 4]; player.setSpeed(speed); notifyListeners(); }
  void cycleSleep() {
    const o = [0, 15, 30, 60];
    sleepMin = o[(o.indexOf(sleepMin) + 1) % 4]; sleepT?.cancel();
    if (sleepMin > 0) sleepT = Timer(Duration(minutes: sleepMin), () { player.pause(); sleepMin = 0; notifyListeners(); });
    notifyListeners();
  }
  Future<void> toggleShuffle(bool on) async { if (on) await player.shuffle(); await player.setShuffleModeEnabled(on); }
  void cycleLoop() { final l = player.loopMode; player.setLoopMode(l == LoopMode.off ? LoopMode.all : l == LoopMode.all ? LoopMode.one : LoopMode.off); }
  void skip(int sec) { final p = player.position + Duration(seconds: sec); player.seek(p < Duration.zero ? Duration.zero : p); }
  Future<void> dlAll() async { for (final t in view.where((t) => !dl.contains(t.src)).toList()) { await toggleDl(t); } }
  Future<void> clearDl() async { for (final t in all) { final f = file(t); if (f.existsSync()) f.deleteSync(); } dl.clear(); notifyListeners(); toast('تم حذف التنزيلات'); }
  int get usageMb { var n = 0; for (final t in all) { if (dl.contains(t.src)) { final f = file(t); if (f.existsSync()) n += f.lengthSync(); } } return (n / 1048576).round(); }

  AudioSource source(Track t) => AudioSource.uri(
        dl.contains(t.src) ? Uri.file(file(t).path) : Uri.parse(t.url),
        tag: MediaItem(id: t.src, title: t.title, artist: 'أسامة الواعظ', album: t.note.isEmpty ? t.cat : t.note, artUri: Uri.parse('${site}icon-512.png')));

  Future<void> play(Track t, List<Track> list) async {
    queue = list; idx = list.indexOf(t); notifyListeners();
    try {
      await player.setAudioSource(ConcatenatingAudioSource(children: [for (final x in list) source(x)]), initialIndex: idx);
      player.play();
    } catch (_) { toast('تعذّر التشغيل. تأكد من الاتصال أو حمّل المقطع أولاً'); }
  }

  void toggleFav(Track t) {
    favs.contains(t.src) ? favs.remove(t.src) : favs.add(t.src);
    sp.setStringList('fav', favs.toList());
    if (tab == 'fav' && favs.isEmpty) tab = 'all';
    notifyListeners();
  }

  Future<void> toggleDl(Track t) async {
    final f = file(t);
    if (dl.contains(t.src)) { if (f.existsSync()) f.deleteSync(); dl.remove(t.src); notifyListeners(); return; }
    if (prog.containsKey(t.src)) return;
    prog[t.src] = 0; notifyListeners();
    try {
      final res = await http.Client().send(http.Request('GET', Uri.parse(t.url)));
      if (res.statusCode != 200) throw 'x';
      final sink = f.openWrite(); var got = 0; final len = res.contentLength ?? 0;
      await for (final c in res.stream) { sink.add(c); got += c.length; if (len > 0) { prog[t.src] = got / len; notifyListeners(); } }
      await sink.close(); dl.add(t.src);
    } catch (_) { if (f.existsSync()) f.deleteSync(); toast('تعذّر التحميل. تأكد من الاتصال والمساحة'); }
    prog.remove(t.src); notifyListeners();
  }
}

final ctl = Ctl();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await JustAudioBackground.init(androidNotificationChannelId: 'com.almanasa.waaedhapp.audio', androidNotificationChannelName: 'الواعظ', androidNotificationOngoing: true);
  runApp(const WaaedhApp());
  ctl.init();
}

class WaaedhApp extends StatelessWidget {
  const WaaedhApp({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: ctl, builder: (c, _) {
        final p = pal(ctl.pi);
        return MaterialApp(
          scaffoldMessengerKey: msg, debugShowCheckedModeBanner: false, title: 'أسامة الواعظ',
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true, scaffoldBackgroundColor: p[3],
              colorScheme: ColorScheme.dark(primary: p[1], surface: p[3]),
              textTheme: GoogleFonts.amiriTextTheme(ThemeData(brightness: Brightness.dark).textTheme)),
          builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
          home: const Boot());
      });
}

class Boot extends StatefulWidget {
  const Boot({super.key});
  @override
  State<Boot> createState() => _BootState();
}

class _BootState extends State<Boot> {
  bool done = false;
  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 2600), () { if (mounted) setState(() => done = true); });
  }
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(duration: const Duration(milliseconds: 800), child: done ? const Home() : const Splash());
}

/// مقدمة: حلقة ذهبية ترسم نفسها، ثم تظهر صورته واسمه
class Splash extends StatefulWidget {
  const Splash({super.key});
  @override
  State<Splash> createState() => _SplashState();
}

class _SplashState extends State<Splash> with SingleTickerProviderStateMixin {
  late final AnimationController k = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200))..forward();
  @override
  void dispose() { k.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final p = pal(0);
    return Scaffold(backgroundColor: p[3], body: Center(child: AnimatedBuilder(animation: k, builder: (_, __) {
      double seg(double a0, double b0) => Curves.easeOutCubic.transform(((k.value - a0) / (b0 - a0)).clamp(0.0, 1.0));
      return Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 190, height: 190, child: CustomPaint(painter: ArcPainter(seg(0, .6), p[1]), child: Center(child: Opacity(
          opacity: seg(.25, .65),
          child: Transform.scale(scale: .8 + .2 * seg(.25, .65), child: const CircleAvatar(radius: 66, backgroundImage: AssetImage('assets/osama-sm.jpg'))))))),
        const SizedBox(height: 22),
        Opacity(opacity: seg(.5, 1), child: Transform.translate(offset: Offset(0, 14 * (1 - seg(.5, 1))), child: Text('أسامة الواعظ', style: disp(44, c: p[2])))),
      ]);
    })));
  }
}

class ArcPainter extends CustomPainter {
  final double v;
  final Color c;
  ArcPainter(this.v, this.c);
  @override
  void paint(Canvas cv, Size s) => cv.drawArc(Offset.zero & s, -m.pi / 2, 2 * m.pi * v, false, Paint()..color = c..style = PaintingStyle.stroke..strokeWidth = 2.5..strokeCap = StrokeCap.round);
  @override
  bool shouldRepaint(ArcPainter o) => o.v != v;
}

class Orn extends StatelessWidget {
  final Color c;
  const Orn(this.c, {super.key});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(horizontal: 60), child: Row(children: [
        Expanded(child: Container(height: 1, color: a(c, .5))),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: SizedBox(width: 22, height: 22, child: CustomPaint(painter: StarPainter(8, c)))),
        Expanded(child: Container(height: 1, color: a(c, .5))),
      ]));
}

Future<bool> ask(BuildContext c, String q) async => (await showDialog<bool>(context: c, builder: (d) => AlertDialog(
      content: Text(q, style: bod(18)),
      actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: Text('إلغاء', style: ui(14))), TextButton(onPressed: () => Navigator.pop(d, true), child: Text('نعم', style: ui(14)))]))) ?? false;

class Home extends StatelessWidget {
  const Home({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: ctl, builder: (context, _) {
        final p = pal(ctl.pi), v = ctl.view, cats = ctl.all.map((t) => t.cat).toSet();
        final tabs = [['all', 'الكل'], if (cats.contains('poems')) ['poems', 'قصائد'], if (cats.contains('quran')) ['quran', 'قرآن'], if (ctl.favs.isNotEmpty) ['fav', 'المفضلة']];
        final h = DateTime.now().hour, hi = h < 5 ? 'ليلة هادئة' : h < 12 ? 'صباح النور' : h < 17 ? 'نهارك سعيد' : h < 21 ? 'مساء الخير' : 'ليلة هادئة';
        final daily = ctl.all.isEmpty ? null : ctl.all[(DateTime.now().millisecondsSinceEpoch ~/ 86400000) % ctl.all.length];
        final cnt = ar('${ctl.dl.length}'), mb = ar('${ctl.usageMb}');
        return Scaffold(
          bottomNavigationBar: const Mini(),
          body: AnimatedContainer(
            duration: const Duration(milliseconds: 900),
            decoration: BoxDecoration(gradient: RadialGradient(center: const Alignment(.9, -.9), radius: 1.5, colors: [a(p[0], .75), p[3]])),
            child: SafeArea(bottom: false, child: CustomScrollView(slivers: [
              SliverToBoxAdapter(child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: 1), duration: const Duration(milliseconds: 1100), curve: Curves.easeOutCubic,
                builder: (c, t, child) => Opacity(opacity: t, child: Transform.scale(scale: .92 + .08 * t, child: child)),
                child: Padding(padding: const EdgeInsets.only(top: 18), child: Column(children: [
                  Text(hi, style: ui(14, c: a(Colors.white, .7))),
                  const SizedBox(height: 10),
                  Container(
                    width: 190, height: 238, padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.only(topLeft: Radius.circular(95), topRight: Radius.circular(95), bottomLeft: Radius.circular(22), bottomRight: Radius.circular(22)),
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [p[2], p[1], p[0]]),
                      boxShadow: [BoxShadow(color: a(p[1], .35), blurRadius: 40)]),
                    child: ClipRRect(
                      borderRadius: const BorderRadius.only(topLeft: Radius.circular(92), topRight: Radius.circular(92), bottomLeft: Radius.circular(19), bottomRight: Radius.circular(19)),
                      child: Image.asset('assets/osama.jpg', fit: BoxFit.cover, alignment: const Alignment(0, -.4)))),
                  const SizedBox(height: 12),
                  ShaderMask(shaderCallback: (r) => LinearGradient(colors: [p[2], p[1], Colors.white]).createShader(r), child: Text('أسامة الواعظ', style: disp(50, c: Colors.white))),
                  Text('قصائد وتلاوات بصوته', style: bod(18, c: a(Colors.white, .8))),
                  const SizedBox(height: 10),
                  Orn(p[1]),
                ])))),
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 4), child: TextField(
                onChanged: ctl.setQ, style: bod(18),
                decoration: InputDecoration(hintText: 'ابحث عن مقطع أو شاعر…', hintStyle: bod(17, c: a(Colors.white, .5)), prefixIcon: const Icon(Icons.search),
                    filled: true, fillColor: a(Colors.white, .08), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none))))),
              if (daily != null && ctl.tab == 'all' && ctl.q.isEmpty) SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(20, 10, 20, 0), child: Material(
                color: Colors.transparent, borderRadius: BorderRadius.circular(26), clipBehavior: Clip.antiAlias,
                child: Ink(
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(26), border: Border.all(color: a(p[1], .4)),
                      gradient: LinearGradient(colors: [a(pal(daily.pi)[0], .95), a(Colors.white, .06)])),
                  child: InkWell(onTap: () { ctl.play(daily, ctl.all); openPlayer(context); }, child: Padding(padding: const EdgeInsets.all(18), child: Row(children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('مقطع اليوم', style: ui(13, c: pal(daily.pi)[2])),
                      Text(daily.title, style: ttl(24, q: daily.cat == 'quran')),
                      if (daily.note.isNotEmpty) Text(daily.note, style: bod(15, c: a(Colors.white, .8))),
                    ])),
                    const SizedBox(width: 12),
                    SizedBox(width: 56, height: 56, child: CustomPaint(painter: StarPainter(daily.stars, pal(daily.pi)[1]), child: const Center(child: Icon(Icons.play_arrow, size: 26)))),
                  ]))))))),
              SliverToBoxAdapter(child: SizedBox(height: 56, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(20, 10, 20, 6), children: [
                for (final t in tabs) Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: ChoiceChip(
                  label: Text(t[1], style: ui(15, c: ctl.tab == t[0] ? Colors.black : Colors.white)), selected: ctl.tab == t[0],
                  onSelected: (_) => ctl.setTab(t[0]), selectedColor: p[1])),
              ]))),
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 6), child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(ctl.dl.isEmpty ? 'لم تحمّل أي مقطع بعد' : '$cnt مقطع محمّل، $mb م.ب', style: ui(12, c: a(Colors.white, .65))),
                TextButton(onPressed: () async { if (await ask(context, 'تحميل كل المقاطع الظاهرة على جهازك؟')) ctl.dlAll(); }, child: Text('تحميل الكل', style: ui(12, c: p[1]))),
                if (ctl.dl.isNotEmpty) TextButton(onPressed: () async { if (await ask(context, 'حذف كل المقاطع المحمّلة؟')) ctl.clearDl(); }, child: Text('حذف التنزيلات', style: ui(12, c: p[1]))),
              ]))),
              if (ctl.loading) const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())))
              else if (ctl.failed) SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(32), child: Column(children: [
                Text('تعذّر تحميل المقاطع. تأكد من الاتصال.', style: bod(17)),
                TextButton(onPressed: ctl.load, child: Text('إعادة المحاولة', style: ui(14)))])))
              else SliverList.builder(itemCount: v.length, itemBuilder: (c, i) => Tile(v[i], v, i)),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ])),
          ),
        );
      });
}

void openPlayer(BuildContext c) => Navigator.push(c, MaterialPageRoute(builder: (_) => const Player(), fullscreenDialog: true));

class Tile extends StatelessWidget {
  final Track t;
  final List<Track> list;
  final int i;
  const Tile(this.t, this.list, this.i, {super.key});
  @override
  Widget build(BuildContext c) {
    final p = pal(t.pi), on = ctl.cur?.src == t.src, d = ctl.dl.contains(t.src), pr = ctl.prog[t.src], f = ctl.favs.contains(t.src), q = t.cat == 'quran';
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1), duration: Duration(milliseconds: 350 + (i % 10) * 60), curve: Curves.easeOutCubic,
      builder: (c, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, (1 - v) * 18), child: child)),
      child: Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 4), child: Material(
        color: a(Colors.white, on ? .15 : .07), borderRadius: BorderRadius.circular(20),
        child: InkWell(borderRadius: BorderRadius.circular(20), onTap: () { ctl.play(t, list); openPlayer(c); },
          child: Padding(padding: const EdgeInsets.fromLTRB(12, 8, 4, 8), child: Row(children: [
            SizedBox(width: 48, height: 48, child: CustomPaint(painter: StarPainter(t.stars, p[1]), child: Center(child: Icon(on ? Icons.graphic_eq : Icons.play_arrow, size: 20)))),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.title, style: ttl(19, q: q)),
              if (t.note.isNotEmpty) Text(t.note, style: bod(15, c: p[2])),
            ])),
            pr != null
                ? SizedBox(width: 48, child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(value: pr, strokeWidth: 2.5))))
                : IconButton(onPressed: () => ctl.toggleDl(t), icon: Icon(d ? Icons.download_done : Icons.download_outlined, color: d ? p[1] : null)),
            IconButton(onPressed: () => ctl.toggleFav(t), icon: Icon(f ? Icons.favorite : Icons.favorite_border, color: f ? p[1] : null)),
          ]))))));
  }
}

class StarPainter extends CustomPainter {
  final int n;
  final Color c;
  StarPainter(this.n, this.c);
  @override
  void paint(Canvas cv, Size s) {
    final o = s.center(Offset.zero), r = s.width * .48, path = Path();
    for (var j = 0; j < n * 2; j++) {
      final an = j / (n * 2) * 2 * m.pi - m.pi / 2, rr = j.isEven ? r : r * .55, q = o + Offset(m.cos(an) * rr, m.sin(an) * rr);
      j == 0 ? path.moveTo(q.dx, q.dy) : path.lineTo(q.dx, q.dy);
    }
    path.close();
    cv.drawPath(path, Paint()..color = a(c, .22));
    cv.drawPath(path, Paint()..color = c..style = PaintingStyle.stroke..strokeWidth = 1.3);
  }
  @override
  bool shouldRepaint(StarPainter o) => o.n != n || o.c != c;
}

class PlayBtn extends StatelessWidget {
  final double size;
  const PlayBtn({super.key, this.size = 56});
  @override
  Widget build(BuildContext c) => StreamBuilder<PlayerState>(stream: ctl.player.playerStateStream, builder: (c, s) {
        final st = s.data, playing = st?.playing ?? false;
        final busy = st?.processingState == ProcessingState.loading || st?.processingState == ProcessingState.buffering;
        return Material(color: pal(ctl.pi)[1], shape: const CircleBorder(), child: InkWell(
          customBorder: const CircleBorder(), onTap: () => playing ? ctl.player.pause() : ctl.player.play(),
          child: SizedBox(width: size, height: size, child: busy
              ? const Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator(strokeWidth: 3, color: Colors.black))
              : Icon(playing ? Icons.pause : Icons.play_arrow, color: Colors.black, size: size * .55))));
      });
}

class Mini extends StatelessWidget {
  const Mini({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: ctl, builder: (c, _) {
        final t = ctl.cur, p = pal(ctl.pi);
        if (t == null) return const SizedBox.shrink();
        return SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 10), child: Material(
          color: a(p[3], .97), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24), side: BorderSide(color: a(p[1], .5))),
          child: InkWell(borderRadius: BorderRadius.circular(24), onTap: () => openPlayer(c), child: Padding(padding: const EdgeInsets.all(8), child: Row(children: [
            const CircleAvatar(radius: 22, backgroundImage: AssetImage('assets/osama-sm.jpg')),
            const SizedBox(width: 12),
            Expanded(child: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: ttl(17, q: t.cat == 'quran'))),
            const PlayBtn(size: 44),
          ]))))));
      });
}

Widget pill(String l, IconData ic, bool on, Color p, VoidCallback f) => Material(
    color: on ? p : a(Colors.white, .1), borderRadius: BorderRadius.circular(99),
    child: InkWell(borderRadius: BorderRadius.circular(99), onTap: f, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(ic, size: 16, color: on ? Colors.black : null), const SizedBox(width: 6), Text(l, style: ui(12, c: on ? Colors.black : null))]))));

class Player extends StatefulWidget {
  const Player({super.key});
  @override
  State<Player> createState() => _PlayerState();
}

class _PlayerState extends State<Player> with SingleTickerProviderStateMixin {
  late final AnimationController tk = AnimationController(vsync: this, duration: const Duration(seconds: 40))..repeat();
  @override
  void dispose() { tk.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: ctl, builder: (c, _) {
        final t = ctl.cur, p = pal(ctl.pi);
        if (t == null) return const Scaffold();
        final f = ctl.favs.contains(t.src), d = ctl.dl.contains(t.src), pr = ctl.prog[t.src], q = t.cat == 'quran';
        return Scaffold(body: Container(
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [a(p[0], .9), p[3]])),
          child: SafeArea(child: Column(children: [
            IconButton(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.keyboard_arrow_down, size: 34)),
            Expanded(child: Center(child: AspectRatio(aspectRatio: 1, child: GestureDetector(onTap: ctl.nextViz, child: Padding(padding: const EdgeInsets.all(12), child: Stack(alignment: Alignment.center, children: [
              StreamBuilder<bool>(stream: ctl.player.playingStream, builder: (c, s) => AnimatedBuilder(animation: tk, builder: (c, _) =>
                  CustomPaint(size: Size.infinite, painter: RingPainter(tk.value * 40, s.data ?? false, p, t.stars, ctl.vz)))),
              AnimatedOpacity(opacity: ctl.vz == 0 ? 1 : 0, duration: const Duration(milliseconds: 400), child: FractionallySizedBox(widthFactor: .46, child: AspectRatio(aspectRatio: 1, child: DecoratedBox(decoration: BoxDecoration(
                shape: BoxShape.circle, border: Border.all(color: p[1], width: 3),
                image: const DecorationImage(image: AssetImage('assets/osama-sm.jpg'), fit: BoxFit.cover)))))),
            ])))))),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Column(children: [
              Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2), decoration: BoxDecoration(borderRadius: BorderRadius.circular(99), border: Border.all(color: a(p[1], .6))),
                  child: Text(q ? 'تلاوة' : 'قصيدة', style: ui(12, c: p[2]))),
              const SizedBox(height: 6),
              Text(t.title, textAlign: TextAlign.center, style: ttl(30, q: q)),
              if (t.note.isNotEmpty) Text(t.note, style: bod(18, c: p[2])),
            ])),
            StreamBuilder<Duration?>(stream: ctl.player.durationStream, builder: (c, ds) {
              final dur = ds.data ?? Duration.zero;
              return StreamBuilder<Duration>(stream: ctl.player.positionStream, builder: (c, ps) {
                final pos = ps.data ?? Duration.zero, mx = m.max(1, dur.inMilliseconds).toDouble();
                return Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Row(children: [
                  Text(fmt(pos), style: ui(13)),
                  Expanded(child: Slider(value: pos.inMilliseconds.clamp(0, mx.toInt()).toDouble(), max: mx, activeColor: p[1], inactiveColor: a(Colors.white, .2),
                      onChanged: (v) => ctl.player.seek(Duration(milliseconds: v.round())))),
                  Text(fmt(dur), style: ui(13)),
                ]));
              });
            }),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              StreamBuilder<bool>(stream: ctl.player.shuffleModeEnabledStream, builder: (c, s) { final on = s.data ?? false; return IconButton(onPressed: () => ctl.toggleShuffle(!on), icon: Icon(Icons.shuffle, color: on ? p[1] : null)); }),
              IconButton(iconSize: 36, onPressed: ctl.player.seekToPrevious, icon: const Icon(Icons.skip_previous)),
              const SizedBox(width: 8),
              const PlayBtn(size: 76),
              const SizedBox(width: 8),
              IconButton(iconSize: 36, onPressed: ctl.player.seekToNext, icon: const Icon(Icons.skip_next)),
              StreamBuilder<LoopMode>(stream: ctl.player.loopModeStream, builder: (c, s) { final l = s.data ?? LoopMode.off; return IconButton(onPressed: ctl.cycleLoop, icon: Icon(l == LoopMode.one ? Icons.repeat_one : Icons.repeat, color: l == LoopMode.off ? null : p[1])); }),
            ]),
            const SizedBox(height: 6),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
              pill(f ? 'في المفضلة' : 'أضف للمفضلة', f ? Icons.favorite : Icons.favorite_border, f, p[1], () => ctl.toggleFav(t)),
              pill(pr != null ? 'جارٍ ${ar((pr * 100).round().toString())}٪' : d ? 'محمّل' : 'تحميل للاستماع بدون نت', d ? Icons.download_done : Icons.download_outlined, d, p[1], () => ctl.toggleDl(t)),
              pill('رجوع ${ar('15')} ث', Icons.replay, false, p[1], () => ctl.skip(-15)),
              pill('تقديم ${ar('15')} ث', Icons.forward_5, false, p[1], () => ctl.skip(15)),
              pill('${ar(ctl.speed.toString())}×', Icons.speed, ctl.speed != 1, p[1], ctl.cycleSpeed),
              pill(ctl.sleepMin == 0 ? 'مؤقت النوم' : '${ar('${ctl.sleepMin}')} د', Icons.bedtime_outlined, ctl.sleepMin > 0, p[1], ctl.cycleSleep),
              pill('الشكل: ${['حلقة', 'موجة', 'أعمدة'][ctl.vz]}', Icons.auto_awesome, false, p[1], ctl.nextViz),
              pill('نسخ الرابط', Icons.link, false, p[1], () { Clipboard.setData(const ClipboardData(text: site)); toast('تم نسخ رابط الموقع'); }),
            ])),
            const SizedBox(height: 12),
          ]))));
      });
}

class RingPainter extends CustomPainter {
  final double t;
  final bool on;
  final List<Color> p;
  final int n, vz;
  RingPainter(this.t, this.on, this.p, this.n, this.vz);
  @override
  void paint(Canvas cv, Size s) {
    final c = s.center(Offset.zero), w = s.width, R = w * .29, bass = on ? .3 + .2 * m.sin(t * 3) : 0.0;
    double lv(int k) { final mm = k < 48 ? k : 96 - k; return on ? (.2 + .16 * m.sin(t * 4.3 + mm * .55) * m.sin(t * 1.2 + mm * .2)).abs() : .04; }
    cv.drawCircle(c, R * (.93 + bass * .12), Paint()..color = a(p[1], .15 + bass * .25));
    final star = Path();
    for (var j = 0; j <= n * 2; j++) {
      final an = j / (n * 2) * 2 * m.pi + t * .12, rr = j.isOdd ? R * 1.28 : R * 1.52, o = c + Offset(m.cos(an) * rr, m.sin(an) * rr);
      j == 0 ? star.moveTo(o.dx, o.dy) : star.lineTo(o.dx, o.dy);
    }
    cv.drawPath(star, Paint()..color = a(p[2], .3 + bass * .3)..style = PaintingStyle.stroke..strokeWidth = 1.4);
    final bp = Paint()..strokeWidth = 4..strokeCap = StrokeCap.round..style = PaintingStyle.stroke..shader = LinearGradient(colors: [p[1], p[2]]).createShader(Offset.zero & s);
    if (vz == 0) {
      for (var k = 0; k < 96; k++) {
        final an = k / 96 * 2 * m.pi - m.pi / 2, len = 6 + lv(k) * w * .3;
        cv.drawLine(c + Offset(m.cos(an) * R, m.sin(an) * R), c + Offset(m.cos(an) * (R + len), m.sin(an) * (R + len)), bp);
      }
    } else if (vz == 1) {
      for (var L = 0; L < 3; L++) {
        final path = Path();
        for (var k = 0; k < 96; k++) {
          final x = w * .06 + k / 95 * w * .88, y = c.dy + m.sin(k * .22 + t * 2.2 + L * 1.3) * (.1 + lv(k) * 2) * w * .16;
          k == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
        }
        cv.drawPath(path, bp..strokeWidth = 5 - L * 1.3);
      }
    } else {
      final y0 = c.dy + w * .1, rp = Paint()..color = a(p[1], .25)..strokeWidth = 4..strokeCap = StrokeCap.round;
      for (var k = 0; k < 96; k++) {
        final x = w * .06 + k / 95 * w * .88, h = 6 + lv(k) * w * .5;
        cv.drawLine(Offset(x, y0), Offset(x, y0 - h), bp);
        cv.drawLine(Offset(x, y0 + 8), Offset(x, y0 + 8 + h * .4), rp);
      }
    }
  }
  @override
  bool shouldRepaint(RingPainter o) => true;
}
