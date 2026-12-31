import 'package:drift/drift.dart';

/// حروف يكتبها الناس بأكثر من شكل: «اكامول» تجد «أكامول»، و«قطره» تجد «قطرة».
const _sameLetters = {
  'أ': 'ا',
  'إ': 'ا',
  'آ': 'ا',
  'ٱ': 'ا',
  'ة': 'ه',
  'ى': 'ي',
};

/// النص كما يُقارن في البحث.
String searchText(String s) {
  var out = s;
  _sameLetters.forEach((from, to) => out = out.replaceAll(from, to));
  return out;
}

/// أعمدة [columns] نصًا واحدًا بنفس تحويل [searchText].
String searchSql(List<String> columns) {
  var out = columns.map((c) => "IFNULL($c, '')").join(" || ' ' || ");
  _sameLetters.forEach((from, to) => out = "REPLACE($out, '$from', '$to')");
  return out;
}

/// متغيّر LIKE لنص موجود في أي مكان. % و _ يُبحث عنهما كما كُتبا.
Variable<String> likeAnywhere(String s) => Variable.withString(
  '%${searchText(s).replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%',
);

/// `LIKE ?n` مع المتغيّر الذي يعطيه [likeAnywhere].
String likeSql(int n) => "LIKE ?$n ESCAPE '\\'";

/// كلمات البحث: كلها مطلوبة وبأي ترتيب. متغيّراتها في الاستعلام تبدأ من
/// الرقم [first]، وتُضاف [variables] بعد متغيّراته.
class SearchWords {
  SearchWords(String query, {required this.first})
    : words = query.trim().split(RegExp(r'\s+')).where((w) => w != '').toList();

  final int first;
  final List<String> words;

  /// [match] يعطي شرط الكلمة الواحدة من `LIKE ?n`.
  String where(String Function(String like) match) => words.isEmpty
      ? '1'
      : [
          for (var i = 0; i < words.length; i++)
            '(${match(likeSql(first + i))})',
        ].join(' AND ');

  List<Variable> get variables => words.map(likeAnywhere).toList();
}
