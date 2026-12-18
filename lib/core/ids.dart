import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// معرّف فريد عالميًا (UUID v7: مرتب زمنيًا، يُولَّد دون إنترنت).
String newId() => _uuid.v7();
