/// تعبير SQL لاسم المستخدم الذي سجّل العملية: الاسم الظاهر، وإلا اسم الدخول.
///
/// يرجع NULL إذا لم يكن الحساب معروفًا على هذا الجهاز.
String userNameSql(String idColumn) =>
    "(SELECT CASE WHEN u.display_name <> '' THEN u.display_name ELSE u.email END "
    'FROM app_users u WHERE u.id = $idColumn)';

/// ما يُعرض عندما لا يُعرف صاحب العملية.
const unknownUser = '—';
